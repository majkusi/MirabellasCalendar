-- Central data layer: every change, local or received, goes through here so
-- validation and permission checks happen in exactly one place.
local _, ns = ...
local MC, U, M, R, S = ns.MC, ns.Util, ns.Model, ns.Recurrence, ns.Signups
local Store = {}
ns.Store = Store

local PRUNE_AFTER_DAYS = 30

local function G() return MC.db.global end

function Store:Get(id)
  local ev = G().events[id]
  if ev and not ev.deleted then return ev end
end

function Store:Entries(key)
  return G().signups[key] or {}
end

local function changed(what, ...)
  MC:Fire("MC_DATA_CHANGED", what, ...)
end

------------------------------------------------------------------------
-- Applying versions (from the network or from local edits)
------------------------------------------------------------------------

-- Returns accepted(bool), wasNew(bool)
function Store:ApplyEvent(inc)
  if type(inc) ~= "table" or type(inc.g) ~= "string" then return false end
  if not ns.Groups:AmMember(inc.g) then return false end
  if G().pruned[inc.id] then return false end
  local existing = G().events[inc.id]
  local ok, why = M.AcceptEvent(existing, inc, function(n) return ns.Groups:IsAdmin(inc.g, n) end)
  if not ok then
    MC:Debug("event %s rejected: %s", tostring(inc.id), tostring(why))
    if why == "no permission" then
      -- Maybe the officer list hasn't reached me yet: retry when the roster changes.
      local p = self.parked[inc.id]
      if not p or M.IsNewer(inc, p) then self.parked[inc.id] = U.CopyTable(inc) end
    end
    return false
  end
  self.parked[inc.id] = nil
  local copy = U.CopyTable(inc)
  G().events[inc.id] = copy
  if copy.deleted then
    copy.delAt = copy.at
    self:DropSignups(inc.id)
  end
  changed("event", inc.id)
  return true, existing == nil and not copy.deleted
end

Store.parked = {} -- [eventId] = event version rejected for "no permission" (session only)

function Store:RetryParked()
  local list = self.parked
  self.parked = {}
  for _, ev in pairs(list) do
    local ok, isNew = self:ApplyEvent(ev)
    if ok then
      ns.Comm:Relay(ev.g, { t = "EVT", g = ev.g, e = { ev } }, "WHISPER")
      if isNew and ev.creator ~= MC:Me() then ns.Notify:NewEvent(ev) end
    end
  end
end

MC:On("MC_GROUPS_CHANGED", function() Store:RetryParked() end)

function Store:DropSignups(eventId)
  local prefix = eventId .. "@"
  for key in pairs(G().signups) do
    if key:sub(1, #prefix) == prefix then G().signups[key] = nil end
  end
end

-- One player's entry for one occurrence. Returns true if stored.
function Store:ApplySignup(key, player, entry)
  local id, day = M.SplitOccKey(key)
  local ev = id and self:Get(id)
  if not ev or type(player) ~= "string" or #player > 64 then return false end
  if not S.ValidEntry(entry) then return false end
  -- Only the player themselves, their confirmed alt, the creator or a group
  -- officer may write it.
  if entry.by ~= player and not ns.Alts:Linked(entry.by, player)
    and not M.CanEdit(ev, entry.by, function(n) return ns.Groups:IsAdmin(ev.g, n) end) then
    return false
  end
  local list = G().signups[key]
  if not list then
    list = {}
    G().signups[key] = list
  end
  if S.Merge(list, player, entry) then
    changed("signup", key, player, day)
    return true
  end
  return false
end

------------------------------------------------------------------------
-- Local edits (create a new version, apply it, publish it)
------------------------------------------------------------------------
local function nextVersion(existing, fields)
  local ev = existing and U.CopyTable(existing) or {}
  for k, v in pairs(fields) do ev[k] = v end
  ev.ver = (existing and existing.ver or 0) + 1
  ev.at = math.max(MC:Now(), existing and (existing.at or 0) + 1 or 0)
  ev.by = MC:Me()
  return ev
end

-- Optional fields the editor may clear
local OPTIONAL = { "rec", "desc", "act" }

-- fields: everything from the editor (partial = true: only the given fields
-- change). Returns the stored event or nil, err.
function Store:SaveEvent(fields, existingId, partial)
  local existing = existingId and self:Get(existingId)
  if existing then
    if not ns.Groups:CanEditEvent(existing) then return nil, "no permission" end
    fields.creator, fields.g, fields.id = existing.creator, existing.g, existing.id
  else
    fields.creator = MC:Me()
    fields.id = M.NewId(MC:Me(), MC:Now(), math.random)
  end
  local ev = nextVersion(existing, fields)
  if not partial then
    -- Fields cleared in the editor must be removed from the copy too.
    for _, k in ipairs(OPTIONAL) do
      if fields[k] == nil then ev[k] = nil end
    end
  end
  local ok, why = M.ValidateEvent(ev)
  if not ok then return nil, why end
  if not self:ApplyEvent(ev) then return nil, "rejected" end
  MC.db.char.seen[ev.id] = true
  ns.Comm:PublishEvent(ev)
  return ev
end

function Store:DeleteEvent(id)
  local existing = self:Get(id)
  if not existing or not ns.Groups:CanEditEvent(existing) then return false end
  local tomb = {
    id = existing.id, g = existing.g, creator = existing.creator, deleted = true,
    ver = existing.ver + 1, at = math.max(MC:Now(), (existing.at or 0) + 1), by = MC:Me(),
  }
  if not self:ApplyEvent(tomb) then return false end
  ns.Comm:PublishEvent(tomb)
  return true
end

function Store:CancelOccurrence(id, day)
  local existing = self:Get(id)
  if not existing or not ns.Groups:CanEditEvent(existing) then return false end
  local ex = U.CopyTable(existing.exceptions or {})
  ex[day] = true
  return self:SaveEvent({ exceptions = ex }, id, true) ~= nil
end

-- My sign-up for an occurrence across my characters (me and confirmed alts):
-- returns name, entry. An active answer (yes / maybe) wins over a "no".
function Store:MyEntry(key)
  local entries = self:Entries(key)
  local declined
  for _, name in ipairs(ns.Alts:Mine()) do
    local e = entries[name]
    if e and not e.w then
      if e.s ~= "no" then return name, e end
      declined = declined or name
    end
  end
  if declined then return declined, entries[declined] end
end

-- Sets my own sign-up, or (as = name) one of my confirmed alts'.
-- One person keeps one spot: my other characters' entries are withdrawn.
function Store:SetSignup(key, status, role, note, as)
  local me = MC:Me()
  as = as or me
  if not ns.Alts:IsMine(as) then return false end
  local old = self:Entries(key)[as]
  local classFile
  if as == me then
    classFile = select(2, UnitClass("player"))
  else
    local info = ns.Alts:Info(as)
    classFile = info and info.cl or (old and old.c)
  end
  local entry = {
    s = status, r = role, c = classFile,
    n = (note and note ~= "") and note:sub(1, 120) or nil,
    t = math.max(MC:Now(), old and old.t + 1 or 0),
    by = me,
  }
  if not self:ApplySignup(key, as, entry) then return false end
  MC.db.char.answered[key] = true
  ns.Notify:MarkViewed(M.SplitOccKey(key))
  local ev = self:Get(M.SplitOccKey(key))
  -- Others need both claims to accept a sign-up written for an alt.
  if as ~= me and ev then ns.Comm:PublishClaims(ev.g, { [me] = true, [as] = true }) end
  ns.Comm:PublishSignup(key, as, entry)
  for _, other in ipairs(ns.Alts:Mine()) do
    local e = self:Entries(key)[other]
    if other ~= as and e and not e.w then
      local w = { s = "no", w = true, r = e.r, c = e.c, t = math.max(MC:Now(), e.t + 1), by = me }
      if self:ApplySignup(key, other, w) then ns.Comm:PublishSignup(key, other, w) end
    end
  end
  return true
end

-- Organizer changes someone's sign-up.
-- status: "yes" | "maybe" | "no", "remove" (taken off the list), nil = keep.
-- role: new role, nil = keep.
function Store:SetSignupFor(key, player, status, role)
  local old = self:Entries(key)[player]
  local entry = {
    s = status == "remove" and "no" or status or (old and old.s) or "yes",
    w = status == "remove" or nil,
    r = role or (old and old.r) or "dps", c = old and old.c, n = old and old.n,
    t = math.max(MC:Now(), old and old.t + 1 or 0), by = MC:Me(),
  }
  if self:ApplySignup(key, player, entry) then
    ns.Comm:PublishSignup(key, player, entry)
    return true
  end
  return false
end

------------------------------------------------------------------------
-- Queries
------------------------------------------------------------------------

-- All visible occurrences in [fromDay, toDay] sorted by time.
-- groupFilter: nil = all my groups, else a group id.
function Store:Occurrences(fromDay, toDay, groupFilter)
  local out = {}
  for id, ev in pairs(G().events) do
    if not ev.deleted and (not groupFilter or ev.g == groupFilter) and ns.Groups:AmMember(ev.g) then
      for _, day in ipairs(R.Occurrences(ev, fromDay, toDay)) do
        out[#out + 1] = { ev = ev, day = day, key = M.OccKey(id, day) }
      end
    end
  end
  table.sort(out, function(a, b)
    if a.day ~= b.day then return a.day < b.day end
    if a.ev.startMin ~= b.ev.startMin then return a.ev.startMin < b.ev.startMin end
    return a.ev.id < b.ev.id
  end)
  return out
end

-- Upcoming occurrences without an answer from me (for the minimap counter)
function Store:Unanswered(days)
  local today = MC:Today()
  local nowEpoch = MC:Now()
  local n, list = 0, {}
  for _, o in ipairs(self:Occurrences(today, today + (days or 14))) do
    if not self:MyEntry(o.key) and not MC.db.char.answered[o.key]
      and MC:OccStart(o.ev, o.day) > nowEpoch then
      n = n + 1
      list[#list + 1] = o
    end
  end
  return n, list
end

------------------------------------------------------------------------
-- Housekeeping
------------------------------------------------------------------------
function Store:Prune()
  local g = G()
  local today = MC:Today()
  local now = MC:Now()
  for id, ev in pairs(g.events) do
    local drop
    if ev.deleted then
      drop = (now - (ev.delAt or ev.at or 0)) > PRUNE_AFTER_DAYS * 86400
    elseif not g.groups[ev.g] then
      drop = true
    else
      local last = R.LastDay(ev)
      drop = last ~= nil and last < today - PRUNE_AFTER_DAYS
    end
    if drop then
      g.events[id] = nil
      g.pruned[id] = now
      self:DropSignups(id)
      MC.db.char.seen[id] = nil
      MC.db.char.viewed[id] = nil
    end
  end
  for key in pairs(g.signups) do
    local id, day = M.SplitOccKey(key)
    if not g.events[id] or (day and day < today - PRUNE_AFTER_DAYS) then g.signups[key] = nil end
  end
  for id, t in pairs(g.pruned) do
    if now - t > 90 * 86400 then g.pruned[id] = nil end
  end
  local c = MC.db.char
  for key in pairs(c.answered) do
    local id = M.SplitOccKey(key)
    if not g.events[id] then c.answered[key] = nil end
  end
  for key in pairs(c.reminded) do
    local id = M.SplitOccKey(key)
    if not g.events[id] then c.reminded[key] = nil end
  end
  for code, t in pairs(c.requests) do
    if now - t > 14 * 86400 then c.requests[code] = nil end
  end
end
