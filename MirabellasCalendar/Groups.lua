-- Groups: the guild group (guild members + permanent guests) and custom
-- groups (friends). Membership, officer checks, join codes, join requests
-- and the hidden presence channels that join codes map to.
local _, ns = ...
local MC, U, M, L = ns.MC, ns.Util, ns.Model, ns.L
local Groups = {}
ns.Groups = Groups

local ONLINE_WINDOW = 12 * 60 -- seconds a presence ping counts as "online"
local CHANNEL_PREFIX = "MCal"

Groups.ranks = {}         -- [fullName] = rankIndex (my guild, from the guild roster)
Groups.ranksLoaded = false
Groups.guildOffline = {}  -- [fullName] = true  offline according to the last guild roster
Groups.guildInfo = {}     -- [fullName] = { lv, cl }  from the last guild roster
Groups.guildScanAt = 0    -- GetTime() of that roster
Groups.seen = {}          -- [gid] = { [name] = time last heard from }
Groups.joined = {}        -- [channelName] = true

local function DB() return MC.db.global end

------------------------------------------------------------------------
-- Guild
------------------------------------------------------------------------
function Groups:MyGuildId()
  if not IsInGuild() then return nil end
  local name, _, _, realm = GetGuildInfo("player")
  if not name then return self.lastGuildId end
  self.lastGuildId = "G:" .. name .. "-" .. (realm or MC:Realm())
  self.lastGuildName = name
  return self.lastGuildId
end

function Groups:EnsureGuildGroup()
  local gid = self:MyGuildId()
  if not gid then return end
  if not DB().groups[gid] then
    -- Local placeholder (ver 0): replaced by any real version from the guild.
    DB().groups[gid] = {
      id = gid, kind = "guild", name = self.lastGuildName, guild = self.lastGuildName,
      admins = {}, guests = {}, adminRank = 1, ver = 0, at = 0, by = MC:Me(),
    }
    MC:Fire("MC_GROUPS_CHANGED")
  end
end

function Groups:ScanGuildRoster()
  if not IsInGuild() then
    wipe(self.ranks)
    self.ranksLoaded = false
    return
  end
  local n = GetNumGuildMembers()
  if not n or n == 0 then return end
  local ranks, offline, info = {}, {}, {}
  for i = 1, n do
    local name, _, rankIndex, level, _, _, _, _, isOnline, _, classFile = GetGuildRosterInfo(i)
    name = MC:Full(name)
    if name then
      ranks[name] = rankIndex
      if not isOnline then offline[name] = true end
      info[name] = { lv = level, cl = classFile }
    end
  end
  self.ranks = ranks
  self.guildOffline = offline
  self.guildInfo = info
  self.guildScanAt = GetTime()
  self.ranksLoaded = true
  self:EnsureGuildGroup()
  self:ScheduleAdminSnapshot()
  -- Ranks decide who is an officer: let open windows update.
  MC:Fire("MC_GROUPS_CHANGED")
end

function Groups:RequestGuildRoster()
  if not IsInGuild() then return end
  if C_GuildInfo and C_GuildInfo.GuildRoster then
    C_GuildInfo.GuildRoster()
  elseif GuildRoster then
    GuildRoster()
  end
end

-- /mcal debug guild : prints what the addon sees about the guild and ranks
function Groups:PrintDiagnostics()
  local name, rankName, rankIndex, realm = GetGuildInfo("player")
  local gid = self:MyGuildId()
  local g = gid and DB().groups[gid]
  local me = MC:Me()
  MC:Print("IsInGuild=%s  GetGuildInfo: name=%s rank=%s index=%s realm=%s",
    tostring(IsInGuild()), tostring(name), tostring(rankName), tostring(rankIndex), tostring(realm))
  MC:Print("me=%s  guildGroup=%s  officer ranks: 0..%s",
    tostring(me), tostring(gid), tostring(g and g.adminRank or 1))
  MC:Print("roster loaded=%s  members=%d  GetNumGuildMembers=%s  my roster rank=%s",
    tostring(self.ranksLoaded), U.Count(self.ranks), tostring(GetNumGuildMembers()), tostring(self.ranks[me]))
  local sample = {}
  for n in pairs(self.ranks) do
    sample[#sample + 1] = n
    if #sample >= 3 then break end
  end
  MC:Print("roster name sample: %s", table.concat(sample, ", "))
  MC:Print("=> officer=%s  guild master=%s",
    tostring(gid and self:IsAdmin(gid, me)), tostring(gid and self:IsGuildMaster(gid, me)))
end

-- Officers keep a snapshot of the officer list in the guild group roster so
-- guests (who cannot read the guild roster) can verify officer edits too.
function Groups:ScheduleAdminSnapshot()
  if self.snapshotTimer then MC:CancelTimer(self.snapshotTimer) end
  self.snapshotTimer = MC:ScheduleTimer(function()
    self.snapshotTimer = nil
    local gid = self:MyGuildId()
    local g = gid and DB().groups[gid]
    if not g or not self.ranksLoaded or not self:AmAdmin(gid) then return end
    if not g.code and U.Count(g.guests) == 0 then return end -- nobody outside the guild needs it
    local want = self:ComputeGuildAdmins(g)
    local same = U.Count(want) == U.Count(g.admins)
    if same then for n in pairs(want) do if not g.admins[n] then same = false break end end end
    if not same then
      self:UpdateRoster(gid, function(r) r.admins = want end)
    end
  end, 10)
end

function Groups:ComputeGuildAdmins(g)
  local out = {}
  local maxRank = g.adminRank or 1
  for name, rank in pairs(self.ranks) do
    if rank <= maxRank then out[name] = true end
  end
  return out
end

------------------------------------------------------------------------
-- Membership and permissions
------------------------------------------------------------------------
function Groups:Get(gid) return DB().groups[gid] end

function Groups:AmMember(gid)
  local g = DB().groups[gid]
  if not g or DB().left[gid] then return false end
  local me = MC:Me()
  if g.kind == "guild" then
    return gid == self:MyGuildId() or (g.guests and g.guests[me]) == true
  end
  return (g.members and g.members[me]) == true
end

function Groups:IsGuest(gid, name)
  local g = DB().groups[gid]
  return g and g.kind == "guild" and g.guests and g.guests[name] == true or false
end

function Groups:IsMember(gid, name)
  local g = DB().groups[gid]
  if not g or not name then return false end
  if g.kind == "custom" then return (g.members and g.members[name]) == true end
  if (g.guests and g.guests[name]) or (g.admins and g.admins[name]) then return true end
  if gid == self:MyGuildId() then
    if self.ranksLoaded then return self.ranks[name] ~= nil end
    return true -- roster not loaded yet; GUILD-channel traffic is from guildmates anyway
  end
  -- I'm a guest of this guild: anyone in the group's channel who knows the
  -- code is treated as a guild member. Edits are still checked against officers.
  return self.seen[gid] and self.seen[gid][name] ~= nil or false
end

-- My own guild rank comes straight from GetGuildInfo: it is available at once,
-- unlike the guild roster, which arrives later.
function Groups:MyRank()
  if not IsInGuild() then return nil end
  local _, _, rankIndex = GetGuildInfo("player")
  return rankIndex
end

-- Guild rank index (0 = guild master) of a member of MY guild, or nil
function Groups:RankOf(name)
  if name == MC:Me() then
    local r = self:MyRank()
    if r then return r end
  end
  return self.ranks[name]
end

function Groups:IsAdmin(gid, name)
  local g = DB().groups[gid]
  if not g or not name then return false end
  if g.kind == "guild" and gid == self:MyGuildId() then
    local rank = self:RankOf(name)
    if rank ~= nil then return rank <= (g.adminRank or 1) end
  end
  return (g.admins and g.admins[name]) == true
end

function Groups:AmAdmin(gid) return self:IsAdmin(gid, MC:Me()) end

function Groups:IsGuildMaster(gid, name)
  return gid == self:MyGuildId() and self:RankOf(name) == 0
end

function Groups:CanEditEvent(ev)
  return M.CanEdit(ev, MC:Me(), function(n) return self:IsAdmin(ev.g, n) end)
end

-- Groups I belong to, guild first, then by name
function Groups:MyGroups()
  local out = {}
  for gid, g in pairs(DB().groups) do
    if self:AmMember(gid) then out[#out + 1] = g end
  end
  table.sort(out, function(a, b)
    if a.kind ~= b.kind then return a.kind == "guild" end
    return (a.name or "") < (b.name or "")
  end)
  return out
end

function Groups:GroupByCode(code)
  for gid, g in pairs(DB().groups) do
    if g.code == code and self:AmMember(gid) then return gid end
  end
end

------------------------------------------------------------------------
-- Presence (who is online with the addon)
------------------------------------------------------------------------
function Groups:MarkSeen(gid, name)
  if not gid or not name or name == MC:Me() then return end
  self.seen[gid] = self.seen[gid] or {}
  self.seen[gid][name] = GetTime()
end

function Groups:MarkOffline(name)
  for _, list in pairs(self.seen) do list[name] = nil end
end

-- Online members of a group (excluding me). A guildmate the guild roster
-- reports offline, and who hasn't been heard from since, has logged out.
function Groups:Online(gid)
  local out = {}
  local now = GetTime()
  for name, t in pairs(self.seen[gid] or {}) do
    local loggedOut = self.guildOffline[name] and t < self.guildScanAt
    if now - t < ONLINE_WINDOW and not loggedOut and self:IsMember(gid, name) then out[#out + 1] = name end
  end
  table.sort(out)
  return out
end

-- Deterministic election so only `k` members answer a newcomer instead of all.
function Groups:Elected(gid, about, k)
  local me = MC:Me()
  local myScore = U.Hash(me .. "|" .. about)
  local better = 0
  for _, name in ipairs(self:Online(gid)) do
    if name ~= about and U.Hash(name .. "|" .. about) < myScore then better = better + 1 end
  end
  return better < (k or 2)
end

------------------------------------------------------------------------
-- Roster changes
------------------------------------------------------------------------
function Groups:ApplyRoster(inc, sender)
  if type(inc) ~= "table" or type(inc.id) ~= "string" then return false end
  local gid = inc.id
  local existing = DB().groups[gid]
  local me = MC:Me()
  if not existing then
    if DB().left[gid] then return false end
    -- New group: only if it is my guild's group or it lists me.
    local listsMe = (inc.members and inc.members[me]) or (inc.guests and inc.guests[me])
    if not (gid == self:MyGuildId() or listsMe) then return false end
  end
  local ok, why = M.AcceptRoster(existing, inc, function(n) return self:IsAdmin(gid, n) end)
  if not ok and why == "no permission" and self:GuestMayAcceptAdminSnapshot(existing, inc, sender) then
    ok = true
  end
  if not ok then
    MC:Debug("roster %s rejected from %s: %s", gid, tostring(sender), tostring(why))
    return false
  end
  -- Only the guild master may change which ranks count as officers.
  if existing and inc.kind == "guild" and (inc.adminRank or 1) ~= (existing.adminRank or 1)
    and gid == self:MyGuildId() and self.ranksLoaded and not self:IsGuildMaster(gid, inc.by) then
    return false
  end
  DB().groups[gid] = U.CopyTable(inc)
  -- Clear join requests of people who are members now.
  local pend = DB().pending[gid]
  if pend then
    for name in pairs(pend) do
      if (inc.members and inc.members[name]) or (inc.guests and inc.guests[name]) then pend[name] = nil end
    end
  end
  if not self:AmMember(gid) then
    self:RemoveLocal(gid, false)
    MC:Print(L["You are no longer a member of %s."], inc.name or "?")
  end
  self:RefreshChannels()
  MC:Fire("MC_GROUPS_CHANGED")
  if inc.kind == "guild" then self:ScheduleAdminSnapshot() end
  return true
end

local function sameSet(a, b)
  a, b = a or {}, b or {}
  for k in pairs(a) do if not b[k] then return false end end
  for k in pairs(b) do if not a[k] then return false end end
  return true
end

-- Guests cannot read the guild roster, so a newly promoted officer could
-- never get onto their officer list. A guest therefore accepts a guild roster
-- version from a guild member (not another guest) when the ONLY change is the
-- officer list - the same trust guests already give guild members' events.
function Groups:GuestMayAcceptAdminSnapshot(existing, inc, sender)
  if not existing or existing.kind ~= "guild" or inc.kind ~= "guild" then return false end
  if inc.id == self:MyGuildId() then return false end -- guildmates check real ranks
  if not M.IsNewer(inc, existing) then return false end
  if not sender or self:IsGuest(inc.id, sender) or not self:IsMember(inc.id, sender) then return false end
  return inc.code == existing.code and inc.name == existing.name and inc.guild == existing.guild
    and (inc.adminRank or 1) == (existing.adminRank or 1)
    and sameSet(inc.guests, existing.guests) and sameSet(inc.members, existing.members)
end

-- Applies fn to a copy of the roster, bumps the version, stores and publishes it.
function Groups:UpdateRoster(gid, fn, extraTarget)
  local g = DB().groups[gid]
  if not g then return false end
  local r = U.CopyTable(g)
  fn(r)
  r.ver = (g.ver or 0) + 1
  r.at = math.max(MC:Now(), (g.at or 0) + 1)
  r.by = MC:Me()
  if r.kind == "guild" and self:AmAdmin(gid) and gid == self:MyGuildId() and self.ranksLoaded then
    r.admins = self:ComputeGuildAdmins(r)
  end
  if not self:ApplyRoster(r, MC:Me()) then return false end
  ns.Comm:PublishRoster(gid, extraTarget)
  return true
end

function Groups:CreateGroup(name)
  name = strtrim(name or "")
  if name == "" or #name > 64 then return nil end
  local me = MC:Me()
  local gid = string.format("C:%s:%x", me, MC:Now())
  DB().groups[gid] = {
    id = gid, kind = "custom", name = name, code = U.NewCode(math.random),
    admins = { [me] = true }, members = { [me] = true },
    ver = 1, at = MC:Now(), by = me,
  }
  DB().left[gid] = nil
  self:RefreshChannels()
  MC:Fire("MC_GROUPS_CHANGED")
  return gid
end

function Groups:GenerateCode(gid)
  if not self:AmAdmin(gid) then return false end
  return self:UpdateRoster(gid, function(r) r.code = U.NewCode(math.random) end)
end

function Groups:SetAdminRank(gid, rank)
  if not self:IsGuildMaster(gid, MC:Me()) then return false end
  return self:UpdateRoster(gid, function(r) r.adminRank = rank end)
end

function Groups:SetAdmin(gid, name, isAdmin)
  local g = DB().groups[gid]
  if not g or g.kind ~= "custom" or not self:AmAdmin(gid) then return false end
  if not isAdmin and name == MC:Me() and U.Count(g.admins) <= 1 then return false end
  return self:UpdateRoster(gid, function(r) r.admins[name] = isAdmin or nil end)
end

function Groups:RemoveMember(gid, name)
  local g = DB().groups[gid]
  if not g or not self:AmAdmin(gid) or name == MC:Me() then return false end
  return self:UpdateRoster(gid, function(r)
    if r.members then r.members[name] = nil end
    if r.guests then r.guests[name] = nil end
    if r.admins and r.kind == "custom" then r.admins[name] = nil end
    r.removed = r.removed or {}
    r.removed[name] = true
  end, name)
end

-- Forget a group locally (leaving, or being removed)
function Groups:RemoveLocal(gid, markLeft)
  if markLeft then DB().left[gid] = true end
  DB().groups[gid] = nil
  DB().pending[gid] = nil
  for id, ev in pairs(DB().events) do
    if ev.g == gid then
      DB().events[id] = nil
      ns.Store:DropSignups(id)
    end
  end
  self.seen[gid] = nil
  self:RefreshChannels()
  MC:Fire("MC_GROUPS_CHANGED")
  MC:Fire("MC_DATA_CHANGED", "group", gid)
end

function Groups:Leave(gid)
  local g = DB().groups[gid]
  if not g or (g.kind == "guild" and gid == self:MyGuildId()) then return false end
  ns.Comm:SendLeave(gid)
  self:RemoveLocal(gid, true)
  return true
end

------------------------------------------------------------------------
-- Join requests
------------------------------------------------------------------------
function Groups:RequestJoin(input)
  local code = U.NormalizeCode(input)
  if not code then
    MC:Print(L["That is not a valid code (format: XXXX-XXXX-XXXX)."])
    return false
  end
  if self:GroupByCode(code) then
    MC:Print(L["You are already a member of that group."])
    return false
  end
  MC.db.char.requests[code] = MC:Now()
  self:RefreshChannels()
  ns.Comm:SendJoinRequest(code, 0)
  MC:Print(L["Join request sent. An officer has to accept it; you will be notified."])
  return true
end

function Groups:OnJoinRequest(code, name, info)
  local gid = self:GroupByCode(code)
  if not gid then return end
  if self:IsMember(gid, name) and (self:IsGuest(gid, name) or DB().groups[gid].kind == "custom") then
    -- Already accepted (they may have missed the answer): elected members re-send it.
    if self:Elected(gid, name, 1) then ns.Comm:SendJoinResult(name, gid, true) end
    return
  end
  if gid == self:MyGuildId() and self.ranksLoaded and self.ranks[name] then return end -- guildmate
  DB().pending[gid] = DB().pending[gid] or {}
  local isNew = DB().pending[gid][name] == nil
  DB().pending[gid][name] = { t = MC:Now(), cl = info.cl, lv = info.lv }
  MC:Fire("MC_GROUPS_CHANGED")
  if isNew and self:AmAdmin(gid) then ns.Notify:JoinRequest(gid, name) end
end

function Groups:AcceptJoin(gid, name)
  local g = DB().groups[gid]
  if not g or not self:AmAdmin(gid) then return false end
  local ok = self:UpdateRoster(gid, function(r)
    if r.kind == "guild" then
      r.guests = r.guests or {}
      r.guests[name] = true
    else
      r.members = r.members or {}
      r.members[name] = true
    end
    if r.removed then r.removed[name] = nil end
  end)
  if ok then
    if DB().pending[gid] then DB().pending[gid][name] = nil end
    ns.Comm:SendJoinResult(name, gid, true)
    MC:Fire("MC_GROUPS_CHANGED")
  end
  return ok
end

function Groups:DeclineJoin(gid, name)
  local g = DB().groups[gid]
  if not g or not self:AmAdmin(gid) then return false end
  if DB().pending[gid] then DB().pending[gid][name] = nil end
  ns.Comm:SendJoinResult(name, gid, false)
  ns.Comm:SendJoinCleared(g.code, name)
  MC:Fire("MC_GROUPS_CHANGED")
  return true
end

function Groups:OnJoinCleared(code, name)
  local gid = self:GroupByCode(code)
  if gid and DB().pending[gid] then
    DB().pending[gid][name] = nil
    MC:Fire("MC_GROUPS_CHANGED")
  end
end

-- Answer to my own join request
function Groups:OnJoinResult(sender, msg)
  local requests = MC.db.char.requests
  if next(requests) == nil then return end
  if not msg.ok then
    if msg.c and requests[msg.c] then
      requests[msg.c] = nil
      self:RefreshChannels()
      MC:Print(L["Your request to join %s was declined."], tostring(msg.n or "?"))
    end
    return
  end
  local r = msg.ro
  local ok = M.ValidateRoster(r)
  if not ok then return end
  local me = MC:Me()
  if not ((r.members and r.members[me]) or (r.guests and r.guests[me])) then return end
  if not (r.admins and (r.admins[sender] or r.admins[r.by])) then return end
  local wasMember = self:AmMember(r.id)
  DB().left[r.id] = nil
  local existing = DB().groups[r.id]
  if not existing or M.IsNewer(r, existing) then DB().groups[r.id] = U.CopyTable(r) end
  for code in pairs(requests) do
    if code == r.code or self:GroupByCode(code) then requests[code] = nil end
  end
  self:RefreshChannels()
  MC:Fire("MC_GROUPS_CHANGED")
  if not wasMember then
    MC:Print(L["You joined %s!"], r.name)
    ns.Comm:SayHello(r.id)
  end
end

function Groups:OnLeave(gid, name)
  if self:AmAdmin(gid) and self:IsMember(gid, name) then
    local g = DB().groups[gid]
    if (g.members and g.members[name]) or (g.guests and g.guests[name]) then
      self:UpdateRoster(gid, function(r)
        if r.members then r.members[name] = nil end
        if r.guests then r.guests[name] = nil end
        if r.kind == "custom" and r.admins then r.admins[name] = nil end
        r.removed = r.removed or {}
        r.removed[name] = true
      end)
    end
  end
end

------------------------------------------------------------------------
-- Who uses the addon (shared with the group, see Comm SEEN)
------------------------------------------------------------------------
local ADDON_ACTIVE = 30 * 86400   -- "has the addon" = heard from within this time
local FORGET_PEER = 90 * 86400

function Groups:NotePeer(name, gid, t)
  if type(name) ~= "string" or #name > 64 then return false end
  local now = MC:Now()
  t = t or now
  if t > now + 60 then return false end
  local p = DB().peers[name]
  if not p then
    p = { t = 0, g = {} }
    DB().peers[name] = p
  end
  local changed = false
  if t > (p.t or 0) then p.t = t; changed = true end
  if gid and not p.g[gid] then p.g[gid] = true; changed = true end
  return changed
end

function Groups:PrunePeers()
  local now = MC:Now()
  for name, p in pairs(DB().peers) do
    if now - (p.t or 0) > FORGET_PEER then DB().peers[name] = nil end
  end
end

-- Peers of a group heard from recently: { [name] = time }
function Groups:RecentPeers(gid)
  local out, now = {}, MC:Now()
  for name, p in pairs(DB().peers) do
    if now - (p.t or 0) < ADDON_ACTIVE and ((p.g and p.g[gid]) or self:IsMember(gid, name)) then
      out[name] = p.t
    end
  end
  return out
end

function Groups:HasAddon(name)
  if ns.Alts:IsMine(name) then return true end
  local p = DB().peers[name]
  return p ~= nil and MC:Now() - (p.t or 0) < ADDON_ACTIVE
end

function Groups:LastSeen(name)
  if name == MC:Me() then return MC:Now() end
  local p = DB().peers[name]
  return p and p.t
end

function Groups:IsOnline(gid, name)
  if name == MC:Me() then return true end
  if self.ranks[name] ~= nil and self.ranksLoaded and gid == self:MyGuildId() then
    if not self.guildOffline[name] then return true end
  end
  for _, n in ipairs(self:Online(gid)) do if n == name then return true end end
  return false
end

-- Everyone in a group, people (characters linked as alts) together:
-- { withAddon = { person... }, without = { char... } }
-- person = { chars = { char... }, online, seen }; char = { name, lv, cl, online, member, guest, officer }
function Groups:Overview(gid)
  local g = DB().groups[gid]
  if not g then return { withAddon = {}, without = {} } end
  local universe = {}
  if g.kind == "custom" then
    for n in pairs(g.members or {}) do universe[n] = true end
  else
    if gid == self:MyGuildId() and self.ranksLoaded then
      for n in pairs(self.ranks) do universe[n] = true end
    else
      for n in pairs(g.admins or {}) do universe[n] = true end
      for n, p in pairs(DB().peers) do if p.g and p.g[gid] then universe[n] = true end end
    end
    for n in pairs(g.guests or {}) do universe[n] = true end
  end
  universe[MC:Me()] = self:AmMember(gid) or nil

  -- Linked alts join their person even when they aren't in the group themselves.
  local all = {}
  for n in pairs(universe) do all[n] = true end
  local Alts = ns.Alts
  for n in pairs(universe) do
    local cl = DB().links[n]
    for alt in pairs(cl and cl.a or {}) do
      if Alts:Linked(n, alt) then all[alt] = true end
    end
  end
  -- Union-find over confirmed links
  local parent = {}
  local function find(x)
    while parent[x] and parent[x] ~= x do x = parent[x] end
    return x
  end
  for n in pairs(all) do parent[n] = n end
  for n in pairs(all) do
    local cl = DB().links[n]
    for alt in pairs(cl and cl.a or {}) do
      if all[alt] and Alts:Linked(n, alt) then
        local a, b = find(n), find(alt)
        if a ~= b then parent[a < b and b or a] = a < b and a or b end
      end
    end
  end

  local function charInfo(n)
    local info = self.guildInfo[n] or Alts:Info(n) or {}
    return {
      name = n, lv = info.lv, cl = info.cl, online = self:IsOnline(gid, n),
      member = universe[n] == true, guest = self:IsGuest(gid, n), officer = self:IsAdmin(gid, n),
    }
  end
  local persons = {}
  for n in pairs(all) do
    local root = find(n)
    persons[root] = persons[root] or { chars = {} }
    table.insert(persons[root].chars, charInfo(n))
  end

  local out = { withAddon = {}, without = {} }
  for _, p in pairs(persons) do
    local has = false
    for _, c in ipairs(p.chars) do
      if self:HasAddon(c.name) then has = true end
      if c.online then p.online = true end
      local s = self:LastSeen(c.name)
      if s and s > (p.seen or 0) then p.seen = s end
    end
    -- Members first, then the highest level, then by name
    table.sort(p.chars, function(a, b)
      if a.member ~= b.member then return a.member end
      if (a.lv or 0) ~= (b.lv or 0) then return (a.lv or 0) > (b.lv or 0) end
      return a.name < b.name
    end)
    if has then
      out.withAddon[#out.withAddon + 1] = p
    else
      for _, c in ipairs(p.chars) do out.without[#out.without + 1] = c end
    end
  end
  table.sort(out.withAddon, function(a, b)
    if (a.online or false) ~= (b.online or false) then return a.online == true end
    return a.chars[1].name < b.chars[1].name
  end)
  table.sort(out.without, function(a, b)
    if a.online ~= b.online then return a.online end
    return a.name < b.name
  end)
  return out
end

------------------------------------------------------------------------
-- Hidden channels (one per join code)
------------------------------------------------------------------------
function Groups:ChannelName(code)
  return CHANNEL_PREFIX .. code:gsub("-", "")
end

function Groups:ChannelId(code)
  local id = GetChannelName(self:ChannelName(code))
  return (id and id > 0) and id or nil
end

function Groups:CodeForChannel(channelName)
  if type(channelName) ~= "string" then return nil end
  local raw = channelName:match("^" .. CHANNEL_PREFIX .. "(%w+)$")
  return raw and U.NormalizeCode(raw)
end

function Groups:DesiredChannels()
  local want = {}
  for gid, g in pairs(DB().groups) do
    if g.code and self:AmMember(gid) then want[self:ChannelName(g.code)] = g.code end
  end
  for code in pairs(MC.db.char.requests) do want[self:ChannelName(code)] = code end
  return want
end

local function hideChannel(name)
  for i = 1, (NUM_CHAT_WINDOWS or 10) do
    local frame = _G["ChatFrame" .. i]
    if frame then
      if ChatFrame_RemoveChannel then
        pcall(ChatFrame_RemoveChannel, frame, name)
      elseif ChatFrameUtil and ChatFrameUtil.RemoveChannel then
        pcall(ChatFrameUtil.RemoveChannel, frame, name)
      end
    end
  end
end

function Groups:RefreshChannels()
  if InCombatLockdown() then
    self.channelsDirty = true
    return
  end
  local want = self:DesiredChannels()
  -- Leave channels we no longer need (including stale ones from earlier sessions).
  local list = { GetChannelList() }
  for i = 1, #list, 3 do
    local name = list[i + 1]
    if type(name) == "string" and name:sub(1, #CHANNEL_PREFIX) == CHANNEL_PREFIX and not want[name] then
      LeaveChannelByName(name)
      self.joined[name] = nil
    end
  end
  for name, code in pairs(want) do
    if (GetChannelName(name) or 0) == 0 then
      JoinTemporaryChannel(name)
      -- Joined mid-session (new code, just accepted, roster arrived): announce
      -- myself so online members know I'm here. At login Comm:Startup does it.
      local gid = self:GroupByCode(code)
      if gid and ns.Comm.started then
        MC:ScheduleTimer(function() ns.Comm:Ping(gid, true) end, 3)
      end
    end
    self.joined[name] = true
    hideChannel(name)
  end
  -- Removing a channel from chat frames only works after the join completes.
  MC:ScheduleTimer(function() for name in pairs(self.joined) do hideChannel(name) end end, 2)
end

local function isOurChannel(channelName)
  if issecretvalue and issecretvalue(channelName) then return false end
  return type(channelName) == "string" and channelName:find(CHANNEL_PREFIX, 1, true) ~= nil
end

function Groups:Init()
  MC:On("GUILD_ROSTER_UPDATE", function() self:ScanGuildRoster() end)
  MC:On("PLAYER_GUILD_UPDATE", function()
    self:EnsureGuildGroup()
    self:RequestGuildRoster()
    MC:Fire("MC_GROUPS_CHANGED")
  end)
  MC:On("PLAYER_REGEN_ENABLED", function()
    if self.channelsDirty then
      self.channelsDirty = false
      self:RefreshChannels()
    end
  end)
  MC:On("CHAT_MSG_CHANNEL_NOTICE", function(_, _, _, _, _, _, _, _, channelName)
    if isOurChannel(channelName) then hideChannel(channelName) end
  end)
  -- Never print join/leave notices or text for our hidden channels.
  local addFilter = ChatFrame_AddMessageEventFilter or (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter)
  if addFilter then
    -- filter(self, event, arg1..arg9): arg9 is the channel base name
    local function filter(_, _, _, _, _, _, _, _, _, _, channelName)
      if isOurChannel(channelName) then return true end
    end
    addFilter("CHAT_MSG_CHANNEL_NOTICE", filter)
    addFilter("CHAT_MSG_CHANNEL_NOTICE_USER", filter)
    addFilter("CHAT_MSG_CHANNEL", filter)
    addFilter("CHAT_MSG_CHANNEL_JOIN", filter)
    addFilter("CHAT_MSG_CHANNEL_LEAVE", filter)
  end
  self:RequestGuildRoster()
  self:EnsureGuildGroup()
  MC:ScheduleRepeatingTimer(function()
    self:RequestGuildRoster()
  end, 120)
end
