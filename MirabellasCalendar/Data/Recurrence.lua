-- Expands an event's recurrence rule into concrete occurrence days.
--
-- ev.startDay   day number of the first occurrence
-- ev.rec        nil or {
--   type     = "none" | "daily" | "weekly" | "monthly",
--   interval = every N days/weeks/months (default 1),
--   days     = { [1..7] = true }   (weekly; ISO weekdays, Monday = 1)
--   monthMode= "day" | "nth"      (monthly; same day-of-month, or e.g. "2nd Thursday")
--   endType  = "never" | "until" | "count",
--   untilDay = day number (inclusive), count = number of occurrences
-- }
-- ev.exceptions { [day] = true }  cancelled single occurrences
local _, ns = ...
local U = ns.Util
local R = {}
ns.Recurrence = R

local floor, min, max = math.floor, math.min, math.max
local MAX_ITER = 4000

local function recType(ev)
  return ev.rec and ev.rec.type or "none"
end

function R.IsRecurring(ev)
  return recType(ev) ~= "none"
end

-- nth weekday of a month; nth = -1 means last
local function NthWeekdayOfMonth(y, m, wd, nth)
  local first = U.DayFromYMD(y, m, 1)
  if nth == -1 then
    local last = first + U.DaysInMonth(y, m) - 1
    return last - (U.Weekday(last) - wd) % 7
  end
  local d = first + (wd - U.Weekday(first)) % 7 + (nth - 1) * 7
  if d >= first + U.DaysInMonth(y, m) then return nil end
  return d
end
R.NthWeekdayOfMonth = NthWeekdayOfMonth

-- Which "nth weekday" the start day is (1..4, or -1 when it is the 5th = last)
function R.NthOf(day)
  local _, _, d = U.YMDFromDay(day)
  local n = floor((d - 1) / 7) + 1
  if n >= 5 then return -1 end
  return n
end

-- Calls fn(day) for each candidate occurrence in order (exceptions included),
-- starting no earlier than `fromDay` when the rule allows skipping ahead.
-- Stops when fn returns false.
local function Iterate(ev, fromDay, fn)
  local rec = ev.rec or {}
  local t = recType(ev)
  local start = ev.startDay
  local interval = max(1, floor(tonumber(rec.interval) or 1))
  local canSkip = rec.endType ~= "count"

  if t == "none" then
    fn(start)
    return
  end

  if t == "daily" then
    local k = 0
    if canSkip and fromDay > start then k = floor((fromDay - start) / interval) end
    for _ = 1, MAX_ITER do
      if fn(start + k * interval) == false then return end
      k = k + 1
    end
    return
  end

  if t == "weekly" then
    local days = {}
    for wd = 1, 7 do if rec.days and rec.days[wd] then days[#days + 1] = wd end end
    if #days == 0 then days[1] = U.Weekday(start) end
    local week0 = start - (U.Weekday(start) - 1) -- Monday of the start week
    local w = 0
    if canSkip and fromDay > start then w = floor(floor((fromDay - week0) / 7) / interval) end
    for _ = 1, MAX_ITER do
      local monday = week0 + w * 7 * interval
      for _, wd in ipairs(days) do
        local d = monday + wd - 1
        if d >= start then
          if fn(d) == false then return end
        end
      end
      w = w + 1
    end
    return
  end

  if t == "monthly" then
    local y0, m0, d0 = U.YMDFromDay(start)
    local nth = rec.monthMode == "nth" and (rec.nth or R.NthOf(start)) or nil
    local wd = U.Weekday(start)
    local k = 0
    if canSkip and fromDay > start then
      local fy, fm = U.YMDFromDay(fromDay)
      local months = (fy - y0) * 12 + (fm - m0)
      k = max(0, floor(months / interval) - 1)
    end
    for _ = 1, MAX_ITER do
      local y, m = U.AddMonths(y0, m0, k * interval)
      local d
      if nth then
        d = NthWeekdayOfMonth(y, m, wd, nth)
      else
        d = U.DayFromYMD(y, m, min(d0, U.DaysInMonth(y, m)))
      end
      if d and d >= start then
        if fn(d) == false then return end
      end
      k = k + 1
    end
  end
end

-- Returns sorted list of occurrence days within [fromDay, toDay], skipping exceptions.
function R.Occurrences(ev, fromDay, toDay)
  local out = {}
  local rec = ev.rec or {}
  local untilDay = rec.endType == "until" and rec.untilDay or nil
  local count = rec.endType == "count" and max(1, tonumber(rec.count) or 1) or nil
  local n = 0
  Iterate(ev, fromDay, function(d)
    if untilDay and d > untilDay then return false end
    if d > toDay then return false end
    n = n + 1
    if count and n > count then return false end
    if d >= fromDay and not (ev.exceptions and ev.exceptions[d]) then
      out[#out + 1] = d
    end
  end)
  return out
end

-- First occurrence on/after `fromDay` (or nil)
function R.NextOccurrence(ev, fromDay, horizon)
  local list = R.Occurrences(ev, fromDay, fromDay + (horizon or 400))
  return list[1]
end

-- Last occurrence day of a finite series, or nil when it never ends.
function R.LastDay(ev)
  local rec = ev.rec or {}
  local t = recType(ev)
  if t == "none" then return ev.startDay end
  if rec.endType == "until" and rec.untilDay then return rec.untilDay end
  if rec.endType == "count" then
    local last = ev.startDay
    local n, count = 0, max(1, tonumber(rec.count) or 1)
    Iterate(ev, ev.startDay, function(d)
      n = n + 1
      if n > count then return false end
      last = d
    end)
    return last
  end
  return nil
end

return R
