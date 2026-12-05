-- Pure helpers (no WoW API). Calendar math works on "day numbers":
-- whole days since 1970-01-01 in the proleptic Gregorian calendar.
-- Event times are stored as realm wall-clock (day number + minutes after
-- midnight), so a weekly "Thursday 20:00" raid stays at 20:00 realm time
-- across daylight-saving changes.
local _, ns = ...
local U = {}
ns.Util = U

local floor = math.floor

function U.DayFromYMD(y, m, d)
  if m <= 2 then y = y - 1 end
  local era = floor(y / 400)
  local yoe = y - era * 400
  local mp = (m + 9) % 12
  local doy = floor((153 * mp + 2) / 5) + d - 1
  local doe = yoe * 365 + floor(yoe / 4) - floor(yoe / 100) + doy
  return era * 146097 + doe - 719468
end

function U.YMDFromDay(z)
  z = z + 719468
  local era = floor(z / 146097)
  local doe = z - era * 146097
  local yoe = floor((doe - floor(doe / 1460) + floor(doe / 36524) - floor(doe / 146096)) / 365)
  local y = yoe + era * 400
  local doy = doe - (365 * yoe + floor(yoe / 4) - floor(yoe / 100))
  local mp = floor((5 * doy + 2) / 153)
  local d = doy - floor((153 * mp + 2) / 5) + 1
  local m = mp < 10 and mp + 3 or mp - 9
  if m <= 2 then y = y + 1 end
  return y, m, d
end

-- ISO weekday: 1 = Monday ... 7 = Sunday
function U.Weekday(day)
  return (day + 3) % 7 + 1
end

function U.IsLeap(y)
  return (y % 4 == 0 and y % 100 ~= 0) or y % 400 == 0
end

local DIM = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }
function U.DaysInMonth(y, m)
  if m == 2 and U.IsLeap(y) then return 29 end
  return DIM[m]
end

-- Add n months to (y, m); returns new y, m
function U.AddMonths(y, m, n)
  local idx = y * 12 + (m - 1) + n
  return floor(idx / 12), idx % 12 + 1
end

-- "YYYY-MM-DD" <-> day number
function U.ParseDate(s)
  if type(s) ~= "string" then return nil end
  local y, m, d = s:match("^%s*(%d%d%d%d)%-(%d%d?)%-(%d%d?)%s*$")
  y, m, d = tonumber(y), tonumber(m), tonumber(d)
  if not y or m < 1 or m > 12 or d < 1 or d > U.DaysInMonth(y, m) then return nil end
  return U.DayFromYMD(y, m, d)
end

function U.FormatDate(day)
  local y, m, d = U.YMDFromDay(day)
  return string.format("%04d-%02d-%02d", y, m, d)
end

-- "HH:MM" <-> minutes after midnight
function U.ParseTime(s)
  if type(s) ~= "string" then return nil end
  local h, mi = s:match("^%s*(%d%d?):(%d%d)%s*$")
  h, mi = tonumber(h), tonumber(mi)
  if not h or h > 23 or mi > 59 then return nil end
  return h * 60 + mi
end

function U.FormatTime(minutes)
  minutes = minutes % 1440
  return string.format("%02d:%02d", floor(minutes / 60), minutes % 60)
end

-- Realm wall clock -> UTC epoch, given realm offset in seconds (realm - UTC)
function U.WallToEpoch(day, minute, offsetSec)
  return (day * 1440 + minute) * 60 - (offsetSec or 0)
end

-- UTC epoch -> realm wall clock (day, minute)
function U.EpochToWall(epoch, offsetSec)
  local t = epoch + (offsetSec or 0)
  local day = floor(t / 86400)
  return day, floor((t - day * 86400) / 60)
end

-- Normalize "Name" / "Name-Realm" to "Name-Realm"
-- The realm part is normalized like GetNormalizedRealmName ("Argent Dawn" ->
-- "ArgentDawn"), so names from different APIs compare equal.
-- WoW: Forever has no realms; characters have a first and a last name.
-- Names arrive as "First Last", "First-Last" or "First"; the key is "First Last".
function U.ForeverName(name)
  if type(name) ~= "string" then return nil end
  name = name:gsub("%-", " "):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
  if name == "" then return nil end
  return name
end

function U.FullName(name, defaultRealm)
  if type(name) ~= "string" or name == "" then return nil end
  if defaultRealm == "" then return U.ForeverName(name) end
  local short, realm = name:match("^([^-]+)%-(.+)$")
  if short then return short .. "-" .. realm:gsub("[%s%-]", "") end
  return defaultRealm and (name .. "-" .. defaultRealm) or name
end

function U.ShortName(full)
  if type(full) ~= "string" then return "?" end
  return (full:match("^([^-]+)")) or full
end

-- Small stable string hash (djb2, 32-bit)
function U.Hash(s)
  local h = 5381
  for i = 1, #s do
    h = (h * 33 + s:byte(i)) % 4294967296
  end
  return h
end

function U.Count(t)
  local n = 0
  if t then for _ in pairs(t) do n = n + 1 end end
  return n
end

function U.CopyTable(src, seen)
  if type(src) ~= "table" then return src end
  seen = seen or {}
  if seen[src] then return seen[src] end
  local dst = {}
  seen[src] = dst
  for k, v in pairs(src) do dst[U.CopyTable(k, seen)] = U.CopyTable(v, seen) end
  return dst
end

local CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
-- Join code like "K7F3-Q2ZX-9AMP"; rand(n) must return 1..n
function U.NewCode(rand)
  local parts = {}
  for p = 1, 3 do
    local s = {}
    for i = 1, 4 do
      local k = rand(#CODE_ALPHABET)
      s[i] = CODE_ALPHABET:sub(k, k)
    end
    parts[p] = table.concat(s)
  end
  return table.concat(parts, "-")
end

function U.NormalizeCode(s)
  if type(s) ~= "string" then return nil end
  s = s:upper():gsub("[^A-Z0-9]", "")
  if #s ~= 12 then return nil end
  return s:sub(1, 4) .. "-" .. s:sub(5, 8) .. "-" .. s:sub(9, 12)
end

return U
