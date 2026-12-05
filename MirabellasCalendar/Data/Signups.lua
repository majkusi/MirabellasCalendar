-- Sign-ups for one occurrence: entries[playerFullName] = {
--   s = "yes" | "maybe" | "no",  r = "tank" | "heal" | "dps",
--   c = class file (e.g. "WARRIOR"), n = note, t = timestamp, by = who wrote it,
--   w = true: taken off the list - the same person signed up another character,
--       or the organizer removed them (s is "no" so older versions show it as
--       declined; hidden from lists) }
-- Merge is last-write-wins on t (tie: author name), per player.
local _, ns = ...
local S = {}
ns.Signups = S

S.STATUSES = { yes = true, maybe = true, no = true }
S.ROLES = { tank = true, heal = true, dps = true }
S.ROLE_ORDER = { "tank", "heal", "dps" }

local function newer(a, b)
  if not b then return true end
  if (a.t or 0) ~= (b.t or 0) then return (a.t or 0) > (b.t or 0) end
  return tostring(a.by or "") > tostring(b.by or "")
end
S.IsNewer = newer

function S.ValidEntry(e)
  return type(e) == "table"
    and S.STATUSES[e.s] ~= nil
    and (e.r == nil or S.ROLES[e.r] ~= nil)
    and type(e.t) == "number"
    and type(e.by) == "string"
    and (e.n == nil or (type(e.n) == "string" and #e.n <= 120))
    and (e.c == nil or (type(e.c) == "string" and #e.c <= 20))
    and (e.w == nil or (e.w == true and e.s == "no"))
end

-- Returns true if the entry replaced what was stored.
function S.Merge(entries, player, entry)
  if not S.ValidEntry(entry) then return false end
  if newer(entry, entries[player]) then
    entries[player] = entry
    return true
  end
  return false
end

-- Fingerprint used in sync digests to detect differences cheaply.
function S.Fingerprint(entries)
  local n, maxT, sum = 0, 0, 0
  for _, e in pairs(entries) do
    n = n + 1
    local t = e.t or 0
    if t > maxT then maxT = t end
    sum = (sum + t) % 1000000007
  end
  return string.format("%d:%d:%d", n, maxT, sum)
end

-- Splits sign-ups into confirmed per role, bench, maybe and no.
-- caps = { tank = n, heal = n, dps = n }, a cap of 0/nil means "no role limit".
-- size = total raid size (0/nil = unlimited). Order: earliest sign-up first.
function S.Compute(entries, caps, size)
  caps = caps or {}
  local res = {
    roles = { tank = {}, heal = {}, dps = {} },
    bench = {}, maybe = {}, no = {},
    confirmed = 0,
  }
  local yes = {}
  for name, e in pairs(entries or {}) do
    -- withdrawn entries (another character of the same person) are not listed
    if not e.w then
      if e.s == "yes" then
        yes[#yes + 1] = { name = name, e = e }
      elseif e.s == "maybe" then
        res.maybe[#res.maybe + 1] = { name = name, e = e }
      elseif e.s == "no" then
        res.no[#res.no + 1] = { name = name, e = e }
      end
    end
  end
  local function byTime(a, b)
    if (a.e.t or 0) ~= (b.e.t or 0) then return (a.e.t or 0) < (b.e.t or 0) end
    return a.name < b.name
  end
  table.sort(yes, byTime)
  table.sort(res.maybe, byTime)
  table.sort(res.no, byTime)

  for _, p in ipairs(yes) do
    local role = p.e.r or "dps"
    local cap = tonumber(caps[role]) or 0
    local list = res.roles[role]
    local roleFull = cap > 0 and #list >= cap
    local raidFull = (tonumber(size) or 0) > 0 and res.confirmed >= size
    if roleFull or raidFull then
      res.bench[#res.bench + 1] = p
    else
      list[#list + 1] = p
      res.confirmed = res.confirmed + 1
    end
  end
  return res
end

-- Status of a player in the computed result: "confirmed" | "bench" | "maybe" | "no" | nil
function S.PlayerState(res, player)
  for _, role in ipairs(S.ROLE_ORDER) do
    for _, p in ipairs(res.roles[role]) do if p.name == player then return "confirmed", role end end
  end
  for _, p in ipairs(res.bench) do if p.name == player then return "bench", p.e.r end end
  for _, p in ipairs(res.maybe) do if p.name == player then return "maybe", p.e.r end end
  for _, p in ipairs(res.no) do if p.name == player then return "no", p.e.r end end
  return nil
end

return S
