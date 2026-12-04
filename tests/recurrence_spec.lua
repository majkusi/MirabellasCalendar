local T, ns = ...
local U, R = ns.Util, ns.Recurrence
local D = U.DayFromYMD

local function fmt(list)
  local out = {}
  for i, d in ipairs(list) do out[i] = U.FormatDate(d) end
  return out
end

T.describe("Recurrence", function()
  T.it("one-off event", function()
    local ev = { startDay = D(2026, 12, 10) }
    T.same(fmt(R.Occurrences(ev, D(2026, 12, 1), D(2026, 12, 31))), { "2026-12-10" })
    T.same(fmt(R.Occurrences(ev, D(2026, 12, 11), D(2026, 12, 31))), {})
    T.eq(R.LastDay(ev), D(2026, 12, 10))
  end)

  T.it("daily every 2 days with skip-ahead", function()
    local ev = { startDay = D(2026, 1, 1), rec = { type = "daily", interval = 2 } }
    T.same(fmt(R.Occurrences(ev, D(2026, 12, 1), D(2026, 12, 6))),
      { "2026-12-01", "2026-12-03", "2026-12-05" })
  end)

  T.it("weekly on Tue+Thu", function()
    local ev = { startDay = D(2026, 12, 3), -- Thursday
      rec = { type = "weekly", days = { [2] = true, [4] = true } } }
    T.same(fmt(R.Occurrences(ev, D(2026, 12, 1), D(2026, 12, 17))),
      { "2026-12-03", "2026-12-08", "2026-12-10", "2026-12-15", "2026-12-17" })
  end)

  T.it("weekly every 2 weeks, defaults to start weekday", function()
    local ev = { startDay = D(2026, 12, 3), rec = { type = "weekly", interval = 2 } }
    T.same(fmt(R.Occurrences(ev, D(2026, 12, 1), D(2027, 1, 31))),
      { "2026-12-03", "2026-12-17", "2026-12-31", "2027-01-14", "2027-01-28" })
    -- skip-ahead keeps the same parity
    T.same(fmt(R.Occurrences(ev, D(2027, 1, 20), D(2027, 1, 31))), { "2027-01-28" })
  end)

  T.it("monthly by day clamps to month end", function()
    local ev = { startDay = D(2027, 1, 31), rec = { type = "monthly" } }
    T.same(fmt(R.Occurrences(ev, D(2027, 1, 1), D(2027, 4, 30))),
      { "2027-01-31", "2027-02-28", "2027-03-31", "2027-04-30" })
  end)

  T.it("monthly 2nd Thursday", function()
    local ev = { startDay = D(2026, 12, 10), rec = { type = "monthly", monthMode = "nth" } }
    T.same(fmt(R.Occurrences(ev, D(2026, 12, 1), D(2027, 3, 31))),
      { "2026-12-10", "2027-01-14", "2027-02-11", "2027-03-11" })
  end)

  T.it("monthly last Thursday when start is 5th Thursday", function()
    local ev = { startDay = D(2026, 12, 31), rec = { type = "monthly", monthMode = "nth" } }
    T.same(fmt(R.Occurrences(ev, D(2026, 12, 1), D(2027, 2, 28))),
      { "2026-12-31", "2027-01-28", "2027-02-25" })
  end)

  T.it("end by count counts cancelled occurrences", function()
    local ev = { startDay = D(2026, 12, 3),
      rec = { type = "weekly", endType = "count", count = 3 },
      exceptions = { [D(2026, 12, 10)] = true } }
    T.same(fmt(R.Occurrences(ev, D(2026, 12, 1), D(2027, 12, 31))), { "2026-12-03", "2026-12-17" })
    T.eq(R.LastDay(ev), D(2026, 12, 17))
  end)

  T.it("end by date", function()
    local ev = { startDay = D(2026, 12, 3),
      rec = { type = "daily", endType = "until", untilDay = D(2026, 12, 5) } }
    T.same(fmt(R.Occurrences(ev, D(2026, 12, 1), D(2026, 12, 31))),
      { "2026-12-03", "2026-12-04", "2026-12-05" })
    T.eq(R.LastDay(ev), D(2026, 12, 5))
  end)

  T.it("never-ending series has no last day", function()
    T.eq(R.LastDay({ startDay = 1, rec = { type = "weekly" } }), nil)
  end)

  T.it("next occurrence", function()
    local ev = { startDay = D(2026, 12, 3), rec = { type = "weekly" } }
    T.eq(U.FormatDate(R.NextOccurrence(ev, D(2026, 12, 4))), "2026-12-10")
  end)
end)
