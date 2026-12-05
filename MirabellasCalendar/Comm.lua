-- Peer-to-peer sync. Every client keeps a full copy of its groups' data and
-- passes it on, so the event creator does not need to be online.
--
-- Messages (AceSerializer -> LibDeflate -> AceComm, prefix MCAL):
--   PING    {c, hi}        presence on a group's hidden channel (hi = just logged in)
--   HELLO   {g, d, fr}     digest of what I have for group g (fr = just logged in)
--   REQ     {g, e, s, ro, a}  "send me these events / sign-up keys / the roster / alt claims"
--   EVT     {g, e = {...}} event versions (incl. tombstones)
--   SIGS    {g, s = {[key] = {[player] = entry}}}
--   ROSTER  {g, ro}
--   ALTS    {g, a = {[name] = claim}}  alt claims (see Alts.lua)
--   SEEN    {g, p = {[name] = time}}   who was heard with the addon recently (to newcomers)
--   JOINREQ {c, cl, lv}    on the code's channel
--   JOINRES {ok, c, n, ro} whisper to the requester
--   JOINCLR {c, n}         a join request was handled (clears other officers' lists)
--   LEAVE   {g}
--
-- Routing: guild group -> GUILD channel (+ whispers to online guests).
--          custom groups and guests -> whispers to online members, who learn
--          about each other from PINGs on the group's hidden channel.
local _, ns = ...
local MC, M, S, L = ns.MC, ns.Model, ns.Signups, ns.L
local Groups, Store = ns.Groups, ns.Store
local Comm = {}
ns.Comm = Comm

local PREFIX = "MCAL"
local SYNC_INTERVAL = 300
local Ser = LibStub("AceSerializer-3.0")
local LD = LibStub("LibDeflate")

local RESULT = Enum and Enum.SendAddonMessageResult or {}
local RES_LOCKDOWN = RESULT.AddOnMessageLockdown or 11
local RES_OFFLINE = RESULT.TargetOffline or 12

local queue = {}          -- messages waiting for chat lockdown to end
local pendingPush = {}    -- [gid] = { e = {}, s = {}, ro = bool, timer }
local recentlySent = {}   -- ["e:id:ver" / "s:key"] = GetTime()
local lastWhisper = {}    -- [name] = GetTime()
local seenTimer = {}      -- [gid] = timer of a pending SEEN broadcast
local seenSentAt = {}     -- [gid] = GetTime() a SEEN was last sent / heard on GUILD

local function DB() return MC.db.global end

------------------------------------------------------------------------
-- Encoding / sending
------------------------------------------------------------------------
local function encode(msg)
  return LD:EncodeForWoWAddonChannel(LD:CompressDeflate(Ser:Serialize(msg)))
end

local function decode(data)
  local raw = LD:DecodeForWoWAddonChannel(data)
  if not raw then return nil end
  local s = LD:DecompressDeflate(raw)
  if not s then return nil end
  local ok, msg = Ser:Deserialize(s)
  if ok and type(msg) == "table" then return msg end
end

function Comm:Locked()
  return C_ChatInfo.InChatMessagingLockdown ~= nil and C_ChatInfo.InChatMessagingLockdown() == true
end

function Comm:Raw(data, dist, target, prio)
  if dist == "WHISPER" then lastWhisper[target] = GetTime() end
  local requeued = false
  MC:SendCommMessage(PREFIX, data, dist, target, prio or "NORMAL", function(_, _, _, result)
    if result == RES_OFFLINE and dist == "WHISPER" then
      Groups:MarkOffline(target)
    elseif result == RES_LOCKDOWN and not requeued then
      requeued = true
      queue[#queue + 1] = { data, dist, target, prio }
    end
  end)
end

function Comm:Send(msg, dist, target, prio)
  if dist == "CHANNEL" and not target then return end
  if dist == "WHISPER" and (not target or target == MC:Me()) then return end
  if dist == "GUILD" and not IsInGuild() then return end
  local data = encode(msg)
  if self:Locked() then
    queue[#queue + 1] = { data, dist, target, prio }
    return
  end
  self:Raw(data, dist, target, prio)
end

function Comm:FlushQueue()
  if #queue == 0 or self:Locked() then return end
  local q = queue
  queue = {}
  for _, item in ipairs(q) do self:Raw(item[1], item[2], item[3], item[4]) end
end

local function whisper(msg, name, prio) Comm:Send(msg, "WHISPER", name, prio) end

local function amGuildmate(gid)
  return gid ~= nil and gid == Groups:MyGuildId()
end

-- Guildmates of my own guild sync over the GUILD channel instead of whispers.
local function amGuildmateOf(gid, name)
  return amGuildmate(gid) and Groups.ranksLoaded and Groups.ranks[name] ~= nil
end

-- The server only delivers GUILD messages to guild members, so a GUILD sender
-- is a guildmate even if my cached roster predates them; refresh it so that
-- officer checks for them work too.
local lastRosterRequest = 0
local function fromMember(gid, sender, dist)
  if dist == "GUILD" and amGuildmate(gid) then
    if Groups.ranksLoaded and Groups.ranks[sender] == nil and GetTime() - lastRosterRequest > 10 then
      lastRosterRequest = GetTime()
      Groups:RequestGuildRoster()
    end
    return true
  end
  return Groups:IsMember(gid, sender)
end

-- Send to everyone in the group that can currently be reached.
function Comm:Publish(gid, msg, prio, except)
  local g = Groups:Get(gid)
  if not g then return end
  if g.kind == "guild" and amGuildmate(gid) then
    self:Send(msg, "GUILD", nil, prio)
    for _, name in ipairs(Groups:Online(gid)) do
      if name ~= except and Groups:IsGuest(gid, name) then whisper(msg, name, prio) end
    end
  elseif g.kind == "guild" then
    -- I'm a guest: hand it to up to two online guild members, they relay it.
    local n = 0
    for _, name in ipairs(Groups:Online(gid)) do
      if name ~= except and not Groups:IsGuest(gid, name) then
        whisper(msg, name, prio)
        n = n + 1
        if n >= 2 then break end
      end
    end
  else
    for _, name in ipairs(Groups:Online(gid)) do
      if name ~= except then whisper(msg, name, prio) end
    end
  end
end

-- Data that reached me by whisper is passed on to the guild channel.
function Comm:Relay(gid, msg, dist, from)
  if dist == "WHISPER" and amGuildmate(gid) then
    self:Publish(gid, msg, "NORMAL", from)
  end
end

------------------------------------------------------------------------
-- Digests
------------------------------------------------------------------------
function Comm:Digest(gid)
  local d = { e = {}, s = {} }
  local today = MC:Today()
  local events = DB().events
  for id, ev in pairs(events) do
    if ev.g == gid then
      local last = not ev.deleted and ns.Recurrence.LastDay(ev)
      if ev.deleted or last == nil or last >= today - 2 then
        d.e[id] = { ev.ver, ev.at }
      end
    end
  end
  local people = {}
  for key, entries in pairs(DB().signups) do
    local id, day = M.SplitOccKey(key)
    local ev = id and events[id]
    if ev and ev.g == gid and day and day >= today - 2 and next(entries) then
      d.s[key] = S.Fingerprint(entries)
      for player, e in pairs(entries) do
        people[player] = true
        if e.by then people[e.by] = true end
      end
    end
  end
  local g = Groups:Get(gid)
  if g and (g.ver or 0) > 0 then d.r = { g.ver, g.at } end
  for name, cl in pairs(ns.Alts:RelevantClaims(gid, people)) do
    d.a = d.a or {}
    d.a[name] = { cl.ver, cl.at }
  end
  return d
end

local function newerPair(a, b) -- {ver, at}
  if not b then return a ~= nil end
  if not a then return false end
  return M.IsNewer({ ver = a[1], at = a[2] }, { ver = b[1], at = b[2] })
end

------------------------------------------------------------------------
-- Building data messages
------------------------------------------------------------------------
function Comm:EventsMsg(gid, ids)
  local list = {}
  for id in pairs(ids) do
    local ev = DB().events[id]
    if ev and ev.g == gid then list[#list + 1] = ev end
  end
  if #list > 0 then return { t = "EVT", g = gid, e = list } end
end

function Comm:SignupsMsg(gid, keys)
  local out, any = {}, false
  for key in pairs(keys) do
    local entries = DB().signups[key]
    if entries and next(entries) then
      out[key] = entries
      any = true
    end
  end
  if any then return { t = "SIGS", g = gid, s = out } end
end

function Comm:ClaimsMsg(gid, names)
  local out, any = {}, false
  for name in pairs(names) do
    local cl = DB().links[name]
    if cl then
      out[name] = { a = cl.a, ver = cl.ver, at = cl.at, by = cl.by } -- without local flags
      any = true
    end
  end
  if any then return { t = "ALTS", g = gid, a = out } end
end

function Comm:SeenMsg(gid)
  local p = Groups:RecentPeers(gid)
  p[MC:Me()] = MC:Now()
  return { t = "SEEN", g = gid, p = p }
end

function Comm:RosterMsg(gid)
  local g = Groups:Get(gid)
  if g and (g.ver or 0) > 0 then return { t = "ROSTER", g = gid, ro = g } end
end

-- Sends events/sign-ups/roster/alt claims to one person (whisper) or the guild channel.
function Comm:SendData(gid, ids, keys, roster, dist, target, alts)
  local prio = "BULK"
  local sent = GetTime()
  if roster then
    local m = self:RosterMsg(gid)
    if m then self:Send(m, dist, target, prio) end
  end
  -- Claims before sign-ups: a sign-up written by an alt needs them.
  if alts and next(alts) then
    local m = self:ClaimsMsg(gid, alts)
    if m then self:Send(m, dist, target, prio) end
  end
  if ids and next(ids) then
    local m = self:EventsMsg(gid, ids)
    if m then
      self:Send(m, dist, target, prio)
      if dist == "GUILD" then
        for _, ev in ipairs(m.e) do recentlySent["e:" .. ev.id .. ":" .. ev.ver] = sent end
      end
    end
  end
  if keys and next(keys) then
    local m = self:SignupsMsg(gid, keys)
    if m then
      self:Send(m, dist, target, prio)
      if dist == "GUILD" then for key in pairs(m.s) do recentlySent["s:" .. key] = sent end end
    end
  end
end

-- Guild-channel push with duplicate suppression: wait a random moment and
-- drop whatever someone else broadcast in the meantime.
function Comm:ScheduleGuildPush(gid, ids, keys, roster, alts)
  local p = pendingPush[gid]
  if not p then
    p = { e = {}, s = {}, a = {}, ro = false }
    pendingPush[gid] = p
  end
  for id in pairs(ids) do p.e[id] = true end
  for key in pairs(keys) do p.s[key] = true end
  for name in pairs(alts or {}) do p.a[name] = true end
  p.ro = p.ro or roster
  if p.timer then return end
  p.timer = MC:ScheduleTimer(function()
    pendingPush[gid] = nil
    self:SendData(gid, p.e, p.s, p.ro, "GUILD", nil, p.a)
  end, 1 + math.random() * 4)
end

local function suppressEvent(gid, ev)
  local p = pendingPush[gid]
  if not p or not p.e[ev.id] then return end
  local mine = DB().events[ev.id]
  if not mine or not M.IsNewer(mine, ev) then p.e[ev.id] = nil end
end

local function suppressKey(gid, key, incoming)
  local p = pendingPush[gid]
  if not p or not p.s[key] then return end
  for player, e in pairs(DB().signups[key] or {}) do
    local theirs = incoming[player]
    if not theirs or S.IsNewer(e, theirs) then return end -- I still know something they don't
  end
  p.s[key] = nil
end

------------------------------------------------------------------------
-- Handlers
------------------------------------------------------------------------
local H = {}

function H.PING(msg, dist, sender)
  if dist ~= "CHANNEL" or type(msg.c) ~= "string" then return end
  local gid = Groups:GroupByCode(msg.c)
  if not gid then return end
  Groups:MarkSeen(gid, sender)
  if not msg.hi then return end
  -- A newcomer: answer with a presence ping so they know who is online
  -- (one tiny message each), and let two elected members start a sync.
  MC:ScheduleTimer(function() Comm:Ping(gid, false) end, 0.5 + math.random() * 2.5)
  if Groups:IsMember(gid, sender) and not amGuildmateOf(gid, sender) and Groups:Elected(gid, sender, 2) then
    MC:ScheduleTimer(function() Comm:SayHelloTo(gid, sender) end, 0.5 + math.random() * 1.5)
    MC:ScheduleTimer(function() whisper(Comm:SeenMsg(gid), sender, "BULK") end, 3 + math.random() * 2)
  end
end

function H.HELLO(msg, dist, sender)
  local gid = msg.g
  if type(gid) ~= "string" or type(msg.d) ~= "table" then return end
  if not Groups:AmMember(gid) or not fromMember(gid, sender, dist) then return end
  Groups:MarkSeen(gid, sender)
  local theirs, mine = msg.d, Comm:Digest(gid)
  local te, ts = type(theirs.e) == "table" and theirs.e or {}, type(theirs.s) == "table" and theirs.s or {}
  local pushE, pushS, reqE, reqS = {}, {}, {}, {}
  for id, v in pairs(mine.e) do
    if newerPair(v, te[id]) then pushE[id] = true end
  end
  for id, v in pairs(te) do
    if type(id) == "string" and type(v) == "table" and newerPair(v, mine.e[id]) and not DB().pruned[id] then
      reqE[#reqE + 1] = id
    end
  end
  for key, f in pairs(mine.s) do
    if ts[key] ~= f then pushS[key] = true end
  end
  for key, f in pairs(ts) do
    if type(key) == "string" and mine.s[key] ~= f then reqS[#reqS + 1] = key end
  end
  local pushRo = newerPair(mine.r, theirs.r)
  local reqRo = newerPair(theirs.r, mine.r)
  local ta = type(theirs.a) == "table" and theirs.a or {}
  local pushA, reqA = {}, {}
  for name, v in pairs(mine.a or {}) do
    if newerPair(v, ta[name]) then pushA[name] = true end
  end
  for name, v in pairs(ta) do
    if type(name) == "string" and type(v) == "table" and newerPair(v, (mine.a or {})[name])
      and not ns.Alts:Info(name) then
      reqA[#reqA + 1] = name
    end
  end
  local wantSomething = #reqE > 0 or #reqS > 0 or reqRo or #reqA > 0
  local req = { t = "REQ", g = gid, e = reqE, s = reqS, ro = reqRo, a = #reqA > 0 and reqA or nil }

  if msg.fr and dist == "GUILD" then Comm:ScheduleSeen(gid) end

  if dist == "GUILD" then
    if next(pushE) or next(pushS) or pushRo or next(pushA) then
      Comm:ScheduleGuildPush(gid, pushE, pushS, pushRo, pushA)
    end
    if wantSomething and Groups:Elected(gid, sender, 1) then whisper(req, sender, "BULK") end
  else
    Comm:SendData(gid, pushE, pushS, pushRo, "WHISPER", sender, pushA)
    if wantSomething then whisper(req, sender, "BULK") end
  end
end

function H.REQ(msg, dist, sender)
  local gid = msg.g
  if type(gid) ~= "string" or not Groups:AmMember(gid) or not fromMember(gid, sender, dist) then return end
  local ids, keys = {}, {}
  local now = GetTime()
  local viaGuild = amGuildmateOf(gid, sender)
  for _, id in ipairs(type(msg.e) == "table" and msg.e or {}) do
    local ev = DB().events[id]
    if ev and not (viaGuild and recentlySent["e:" .. id .. ":" .. ev.ver]
      and now - recentlySent["e:" .. id .. ":" .. ev.ver] < 10) then
      ids[id] = true
    end
  end
  for _, key in ipairs(type(msg.s) == "table" and msg.s or {}) do
    if not (viaGuild and recentlySent["s:" .. key] and now - recentlySent["s:" .. key] < 10) then
      keys[key] = true
    end
  end
  local alts = {}
  for _, name in ipairs(type(msg.a) == "table" and msg.a or {}) do
    if type(name) == "string" then alts[name] = true end
  end
  if viaGuild then
    Comm:SendData(gid, ids, keys, msg.ro, "GUILD", nil, alts)
  else
    Comm:SendData(gid, ids, keys, msg.ro, "WHISPER", sender, alts)
  end
end

function H.EVT(msg, dist, sender)
  local gid = msg.g
  if type(gid) ~= "string" or type(msg.e) ~= "table" then return end
  if not Groups:AmMember(gid) or not fromMember(gid, sender, dist) then return end
  Groups:MarkSeen(gid, sender)
  local relay = {}
  for _, ev in ipairs(msg.e) do
    if type(ev) == "table" and ev.g == gid then
      if dist == "GUILD" then suppressEvent(gid, ev) end
      local ok, isNew = Store:ApplyEvent(ev)
      if ok then
        relay[#relay + 1] = ev
        if isNew and ev.creator ~= MC:Me() then ns.Notify:NewEvent(ev) end
      end
    end
  end
  if #relay > 0 then Comm:Relay(gid, { t = "EVT", g = gid, e = relay }, dist, sender) end
end

function H.SIGS(msg, dist, sender)
  local gid = msg.g
  if type(gid) ~= "string" or type(msg.s) ~= "table" then return end
  if not Groups:AmMember(gid) or not fromMember(gid, sender, dist) then return end
  Groups:MarkSeen(gid, sender)
  local relay, any, missing = {}, false, {}
  for key, entries in pairs(msg.s) do
    if type(key) == "string" and type(entries) == "table" then
      local id = M.SplitOccKey(key)
      local ev = id and DB().events[id]
      if ev and ev.g == gid then
        if dist == "GUILD" then suppressKey(gid, key, entries) end
        for player, entry in pairs(entries) do
          if Store:ApplySignup(key, player, entry) then
            relay[key] = relay[key] or {}
            relay[key][player] = entry
            any = true
          end
        end
      elseif id and not ev and not DB().pruned[id] then
        missing[#missing + 1] = id
      end
    end
  end
  if any then Comm:Relay(gid, { t = "SIGS", g = gid, s = relay }, dist, sender) end
  if #missing > 0 then whisper({ t = "REQ", g = gid, e = missing, s = {} }, sender, "BULK") end
end

function H.ROSTER(msg, dist, sender)
  local gid = msg.g
  if type(gid) ~= "string" or type(msg.ro) ~= "table" or msg.ro.id ~= gid then return end
  if Groups:Get(gid) and not fromMember(gid, sender, dist) then return end
  if dist == "GUILD" then
    local p = pendingPush[gid]
    if p and p.ro then
      local g = Groups:Get(gid)
      if g and not M.IsNewer(g, msg.ro) then p.ro = false end
    end
  end
  if Groups:ApplyRoster(msg.ro, sender) then
    Comm:Relay(gid, msg, dist, sender)
  end
end

function H.ALTS(msg, dist, sender)
  local gid = msg.g
  if type(gid) ~= "string" or type(msg.a) ~= "table" then return end
  if not Groups:AmMember(gid) or not fromMember(gid, sender, dist) then return end
  Groups:MarkSeen(gid, sender)
  local relay, any = {}, false
  for name, cl in pairs(msg.a) do
    if ns.Alts:ApplyClaim(name, cl, sender) then
      relay[name] = cl
      any = true
    end
  end
  if any then Comm:Relay(gid, { t = "ALTS", g = gid, a = relay }, dist, sender) end
end

-- Someone logged in: whoever is first after a random delay tells the guild
-- channel who uses the addon; the others hear it and stay quiet.
function Comm:ScheduleSeen(gid)
  if seenTimer[gid] or (seenSentAt[gid] and GetTime() - seenSentAt[gid] < 30) then return end
  seenTimer[gid] = MC:ScheduleTimer(function()
    seenTimer[gid] = nil
    seenSentAt[gid] = GetTime()
    self:Send(self:SeenMsg(gid), "GUILD", nil, "BULK")
  end, 2 + math.random() * 6)
end

function H.SEEN(msg, dist, sender)
  local gid = msg.g
  if type(gid) ~= "string" or type(msg.p) ~= "table" then return end
  if not Groups:AmMember(gid) or not fromMember(gid, sender, dist) then return end
  if dist == "GUILD" then
    seenSentAt[gid] = GetTime()
    if seenTimer[gid] then
      MC:CancelTimer(seenTimer[gid])
      seenTimer[gid] = nil
    end
  end
  local n, changed = 0, false
  for name, t in pairs(msg.p) do
    n = n + 1
    if n > 1000 then break end
    if type(t) == "number" and name ~= MC:Me() and Groups:NotePeer(name, gid, t) then changed = true end
  end
  if changed then MC:Fire("MC_DATA_CHANGED", "peers") end
end

function H.JOINREQ(msg, dist, sender)
  if dist ~= "CHANNEL" or type(msg.c) ~= "string" then return end
  Groups:OnJoinRequest(msg.c, sender, {
    cl = type(msg.cl) == "string" and msg.cl:sub(1, 20) or nil,
    lv = tonumber(msg.lv),
  })
end

function H.JOINRES(msg, dist, sender)
  if dist ~= "WHISPER" then return end
  Groups:OnJoinResult(sender, msg)
end

function H.JOINCLR(msg, _dist, sender)
  if type(msg.c) ~= "string" or type(msg.n) ~= "string" then return end
  local gid = Groups:GroupByCode(msg.c)
  if gid and Groups:IsAdmin(gid, sender) then Groups:OnJoinCleared(msg.c, msg.n) end
end

function H.LEAVE(msg, _dist, sender)
  if type(msg.g) == "string" then Groups:OnLeave(msg.g, sender) end
end

function Comm:OnCommReceived(prefix, data, dist, sender)
  if prefix ~= PREFIX then return end
  if issecretvalue and (issecretvalue(data) or issecretvalue(sender)) then return end
  sender = MC:Full(sender)
  if not sender or sender == MC:Me() then return end
  local msg = decode(data)
  if not msg or type(msg.t) ~= "string" then return end
  -- Remember who uses the addon (and in which group)
  local gid = type(msg.g) == "string" and msg.g or (type(msg.c) == "string" and Groups:GroupByCode(msg.c)) or nil
  if gid and not Groups:AmMember(gid) then gid = nil end
  local p = DB().peers[sender]
  local isNew = not p or (gid and not p.g[gid])
  Groups:NotePeer(sender, gid)
  if isNew then MC:Fire("MC_DATA_CHANGED", "peers") end
  local h = H[msg.t]
  if h then
    local ok, err = pcall(h, msg, dist, sender)
    if not ok then MC:Debug("error handling %s from %s: %s", msg.t, sender, tostring(err)) end
  end
end

------------------------------------------------------------------------
-- Outgoing API
------------------------------------------------------------------------
function Comm:PublishEvent(ev)
  self:Publish(ev.g, { t = "EVT", g = ev.g, e = { ev } })
end

function Comm:PublishSignup(key, player, entry)
  local id = M.SplitOccKey(key)
  local ev = DB().events[id]
  if not ev then return end
  self:Publish(ev.g, { t = "SIGS", g = ev.g, s = { [key] = { [player] = entry } } })
end

function Comm:PublishClaims(gid, names)
  local m = self:ClaimsMsg(gid, names)
  if m then self:Publish(gid, m) end
end

function Comm:PublishRoster(gid, extraTarget)
  local m = self:RosterMsg(gid)
  if not m then return end
  self:Publish(gid, m)
  if extraTarget then whisper(m, extraTarget) end
end

function Comm:Ping(gid, hi)
  local g = Groups:Get(gid)
  if not g or not g.code then return end
  local chan = Groups:ChannelId(g.code)
  if chan then self:Send({ t = "PING", c = g.code, hi = hi or nil }, "CHANNEL", chan, "BULK") end
end

function Comm:SayHelloTo(gid, name)
  whisper({ t = "HELLO", g = gid, d = self:Digest(gid) }, name, "BULK")
end

-- Announce myself and start syncing one group
function Comm:SayHello(gid)
  local g = Groups:Get(gid)
  if not g or not Groups:AmMember(gid) then return end
  if g.kind == "guild" and amGuildmate(gid) then
    self:Send({ t = "HELLO", g = gid, d = self:Digest(gid), fr = true }, "GUILD", nil, "BULK")
  end
  self:Ping(gid, true)
end

function Comm:SyncAll(fresh)
  for _, g in ipairs(Groups:MyGroups()) do
    if fresh then
      self:SayHello(g.id)
    else
      -- Periodic: guild over GUILD; others whisper one random online member.
      if g.kind == "guild" and amGuildmate(g.id) then
        self:Send({ t = "HELLO", g = g.id, d = self:Digest(g.id) }, "GUILD", nil, "BULK")
      else
        -- Two random online members, so one who already logged out can't stall it.
        local online = Groups:Online(g.id)
        for _ = 1, math.min(2, #online) do
          local name = table.remove(online, math.random(#online))
          self:SayHelloTo(g.id, name)
        end
      end
      self:Ping(g.id, false)
    end
  end
end

function Comm:SendJoinRequest(code, attempt)
  local chan = Groups:ChannelId(code)
  if not chan then
    if (attempt or 0) < 8 then
      MC:ScheduleTimer(function() self:SendJoinRequest(code, (attempt or 0) + 1) end, 2)
    else
      MC:Print(L["Could not join the group's channel. You may have too many chat channels open."])
    end
    return
  end
  local _, classFile = UnitClass("player")
  self:Send({ t = "JOINREQ", c = code, cl = classFile, lv = UnitLevel("player") }, "CHANNEL", chan)
end

function Comm:SendJoinResult(name, gid, ok)
  local g = Groups:Get(gid)
  if not g then return end
  whisper({ t = "JOINRES", ok = ok, c = g.code, n = g.name, ro = ok and g or nil }, name)
end

function Comm:SendJoinCleared(code, name)
  if not code then return end
  local chan = Groups:ChannelId(code)
  if chan then self:Send({ t = "JOINCLR", c = code, n = name }, "CHANNEL", chan) end
end

function Comm:SendLeave(gid)
  self:Publish(gid, { t = "LEAVE", g = gid })
end

------------------------------------------------------------------------
-- Setup
------------------------------------------------------------------------
function Comm:Startup()
  Groups:RefreshChannels()
  -- Channels need a moment after joining before they accept messages.
  MC:ScheduleTimer(function()
    self.started = true
    self:SyncAll(true)
    for code in pairs(MC.db.char.requests) do self:SendJoinRequest(code, 0) end
  end, 4)
end

function Comm:Init()
  MC.OnCommReceived = function(_, ...) Comm:OnCommReceived(...) end
  MC:RegisterComm(PREFIX, "OnCommReceived")
  MC:ScheduleRepeatingTimer(function() self:FlushQueue() end, 5)
  MC:ScheduleRepeatingTimer(function()
    MC:ScheduleTimer(function() self:SyncAll(false) end, math.random() * 60)
  end, SYNC_INTERVAL)
  -- Clean old duplicate-suppression marks
  MC:ScheduleRepeatingTimer(function()
    local now = GetTime()
    for k, t in pairs(recentlySent) do if now - t > 30 then recentlySent[k] = nil end end
    for k, t in pairs(lastWhisper) do if now - t > 30 then lastWhisper[k] = nil end end
  end, 60)
  MC:On("PLAYER_REGEN_ENABLED", function() self:FlushQueue() end)
  MC:On("ZONE_CHANGED_NEW_AREA", function() self:FlushQueue() end)

  -- Hide "No player named X is currently playing" for our own addon whispers.
  local addFilter = ChatFrame_AddMessageEventFilter or (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter)
  if addFilter and ERR_CHAT_PLAYER_NOT_FOUND_S then
    local escaped = ERR_CHAT_PLAYER_NOT_FOUND_S:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1")
    local pattern = "^" .. (escaped:gsub("%%s", "(.+)")) .. "$"
    addFilter("CHAT_MSG_SYSTEM", function(_, _, text)
      if type(text) ~= "string" or (issecretvalue and issecretvalue(text)) then return end
      local who = text:match(pattern)
      if not who then return end
      local full = MC:Full(who)
      local t = lastWhisper[full] or lastWhisper[who]
      if t and GetTime() - t < 10 then
        Groups:MarkOffline(full)
        return true
      end
    end)
  end
end
