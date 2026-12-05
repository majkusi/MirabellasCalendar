-- Event and group roster schema, validation, versioning and edit permissions.
--
-- Event = {
--   id, g (group id), creator, title, cat ("raid"|"dungeon"|"bg"|"pvp"|"other"),
--   act (activity id or nil), size, caps = {tank, heal, dps},
--   startDay, startMin (realm wall clock), dur (minutes),
--   rec (see Recurrence.lua), exceptions = {[day] = true}, desc,
--   ver, at (server time of last change), by (author of last change),
--   deleted (true = tombstone)
-- }
-- Roster (group) = {
--   id, kind ("guild"|"custom"), name, guild (guild name, kind=guild),
--   code (join code or nil), admins = {[name]=true}, members = {[name]=true} (custom),
--   guests = {[name]=true} (guild), adminRank (guild: ranks 0..adminRank are officers),
--   removed = {[name]=true} (removed or left: never re-added automatically as an alt),
--   ver, at, by
-- }
local _, ns = ...
local U = ns.Util
local M = {}
ns.Model = M

M.CATEGORIES = { "raid", "dungeon", "bg", "pvp", "other" }
local CAT = {}
for _, c in ipairs(M.CATEGORIES) do CAT[c] = true end

local REC_TYPES = { none = true, daily = true, weekly = true, monthly = true }
local END_TYPES = { never = true, ["until"] = true, count = true }

function M.NewId(author, now, rand)
  return string.format("%s:%x:%04x", author, now, rand(65535))
end

-- Is version a newer than b? (ver, then at, then by)
function M.IsNewer(a, b)
  if not b then return true end
  if (a.ver or 0) ~= (b.ver or 0) then return (a.ver or 0) > (b.ver or 0) end
  if (a.at or 0) ~= (b.at or 0) then return (a.at or 0) > (b.at or 0) end
  return tostring(a.by or "") > tostring(b.by or "")
end

local function isInt(v, lo, hi)
  return type(v) == "number" and v == math.floor(v) and v >= lo and v <= hi
end

local function isStr(v, maxLen, allowEmpty)
  return type(v) == "string" and #v <= maxLen and (allowEmpty or #v > 0)
end

local function nameSet(t, maxN)
  if t == nil then return true end
  if type(t) ~= "table" then return false end
  local n = 0
  for k, v in pairs(t) do
    if type(k) ~= "string" or #k > 64 or v ~= true then return false end
    n = n + 1
    if n > maxN then return false end
  end
  return true
end

function M.ValidateEvent(ev)
  if type(ev) ~= "table" then return false, "not a table" end
  if not isStr(ev.id, 100) then return false, "id" end
  if not isStr(ev.g, 120) then return false, "group" end
  if not isStr(ev.creator, 64) then return false, "creator" end
  if not isInt(ev.ver, 1, 1e9) then return false, "ver" end
  if not isInt(ev.at, 0, 4e9) then return false, "at" end
  if not isStr(ev.by, 64) then return false, "by" end
  if ev.deleted then return true end -- tombstones carry no payload
  if not isStr(ev.title, 64) then return false, "title" end
  if not CAT[ev.cat] then return false, "category" end
  if ev.act ~= nil and not isStr(ev.act, 40) then return false, "activity" end
  if not isInt(ev.size, 0, 80) then return false, "size" end
  if type(ev.caps) ~= "table" then return false, "caps" end
  for _, r in ipairs({ "tank", "heal", "dps" }) do
    if not isInt(ev.caps[r] or 0, 0, 80) then return false, "caps." .. r end
  end
  if not isInt(ev.startDay, 0, 200000) then return false, "startDay" end
  if not isInt(ev.startMin, 0, 1439) then return false, "startMin" end
  if not isInt(ev.dur, 0, 24 * 60) then return false, "duration" end
  if ev.desc ~= nil and not isStr(ev.desc, 500, true) then return false, "description" end
  if ev.rec ~= nil then
    local r = ev.rec
    if type(r) ~= "table" or not REC_TYPES[r.type] then return false, "rec.type" end
    if r.interval ~= nil and not isInt(r.interval, 1, 52) then return false, "rec.interval" end
    if r.endType ~= nil and not END_TYPES[r.endType] then return false, "rec.endType" end
    if r.endType == "until" and not isInt(r.untilDay, ev.startDay, 200000) then return false, "rec.untilDay" end
    if r.endType == "count" and not isInt(r.count, 1, 500) then return false, "rec.count" end
    if r.days ~= nil then
      if type(r.days) ~= "table" then return false, "rec.days" end
      for k, v in pairs(r.days) do
        if not isInt(k, 1, 7) or v ~= true then return false, "rec.days" end
      end
    end
    if r.monthMode ~= nil and r.monthMode ~= "day" and r.monthMode ~= "nth" then return false, "rec.monthMode" end
  end
  if ev.exceptions ~= nil then
    if type(ev.exceptions) ~= "table" then return false, "exceptions" end
    local n = 0
    for k, v in pairs(ev.exceptions) do
      n = n + 1
      if n > 400 or not isInt(k, 0, 200000) or v ~= true then return false, "exceptions" end
    end
  end
  return true
end

function M.CanEdit(ev, who, isAdmin)
  if not who then return false end
  return who == ev.creator or (isAdmin and isAdmin(who)) or false
end

-- Decide whether an incoming event version should replace `existing`.
-- isAdmin(name) answers for the event's group.
function M.AcceptEvent(existing, inc, isAdmin)
  local ok, why = M.ValidateEvent(inc)
  if not ok then return false, "invalid: " .. why end
  if existing then
    if existing.creator ~= inc.creator then return false, "creator changed" end
    if existing.g ~= inc.g then return false, "group changed" end
    if not M.IsNewer(inc, existing) then return false, "not newer" end
  end
  if not M.CanEdit(inc, inc.by, isAdmin) then return false, "no permission" end
  return true
end

function M.ValidateRoster(g)
  if type(g) ~= "table" then return false, "not a table" end
  if not isStr(g.id, 120) then return false, "id" end
  if g.kind ~= "guild" and g.kind ~= "custom" then return false, "kind" end
  if not isStr(g.name, 64) then return false, "name" end
  if g.kind == "guild" and not isStr(g.guild, 64) then return false, "guild" end
  if g.code ~= nil and not (type(g.code) == "string" and U.NormalizeCode(g.code) == g.code) then return false, "code" end
  if not nameSet(g.admins, 200) then return false, "admins" end
  if not nameSet(g.members, 500) then return false, "members" end
  if not nameSet(g.guests, 500) then return false, "guests" end
  if not nameSet(g.removed, 500) then return false, "removed" end
  if g.adminRank ~= nil and not isInt(g.adminRank, 0, 9) then return false, "adminRank" end
  if not isInt(g.ver, 1, 1e9) then return false, "ver" end
  if not isInt(g.at, 0, 4e9) then return false, "at" end
  if not isStr(g.by, 64) then return false, "by" end
  return true
end

-- isAdmin(name) answers against the CURRENT local roster (or guild ranks).
function M.AcceptRoster(existing, inc, isAdmin)
  local ok, why = M.ValidateRoster(inc)
  if not ok then return false, "invalid: " .. why end
  if existing then
    if existing.kind ~= inc.kind then return false, "kind changed" end
    if not M.IsNewer(inc, existing) then return false, "not newer" end
    if not isAdmin(inc.by) then return false, "no permission" end
  end
  return true
end

-- Key for one occurrence of an event
function M.OccKey(eventId, day)
  return eventId .. "@" .. day
end

function M.SplitOccKey(key)
  local id, day = key:match("^(.*)@(%d+)$")
  return id, tonumber(day)
end

return M
