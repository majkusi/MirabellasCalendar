local T, ns = ...
local U = ns.Util

T.describe("Util dates", function()
  T.it("epoch day is 1970-01-01 Thursday", function()
    T.eq(U.DayFromYMD(1970, 1, 1), 0)
    T.eq(U.Weekday(0), 4)
  end)

  T.it("round-trips many days", function()
    for day = -1000, 30000, 7 do
      local y, m, d = U.YMDFromDay(day)
      T.eq(U.DayFromYMD(y, m, d), day, "day " .. day)
    end
  end)

  T.it("knows 2026-12-04 is a Friday", function()
    T.eq(U.Weekday(U.DayFromYMD(2026, 12, 4)), 5)
  end)

  T.it("handles leap years", function()
    T.eq(U.DaysInMonth(2028, 2), 29)
    T.eq(U.DaysInMonth(2100, 2), 28)
    T.eq(U.DaysInMonth(2000, 2), 29)
  end)

  T.it("parses and formats dates and times", function()
    local d = U.ParseDate("2027-02-28")
    T.eq(U.FormatDate(d), "2027-02-28")
    T.eq(U.ParseDate("2027-02-29"), nil)
    T.eq(U.ParseDate("garbage"), nil)
    T.eq(U.ParseTime("20:30"), 20 * 60 + 30)
    T.eq(U.ParseTime("24:00"), nil)
    T.eq(U.FormatTime(65), "01:05")
  end)

  T.it("adds months across years", function()
    local y, m = U.AddMonths(2026, 11, 3)
    T.eq(y, 2027); T.eq(m, 2)
    y, m = U.AddMonths(2026, 1, -1)
    T.eq(y, 2025); T.eq(m, 12)
  end)

  T.it("converts wall clock <-> epoch with offset", function()
    local day = U.DayFromYMD(2026, 12, 4)
    local epoch = U.WallToEpoch(day, 20 * 60, 3600) -- realm UTC+1
    local d2, m2 = U.EpochToWall(epoch, 3600)
    T.eq(d2, day); T.eq(m2, 20 * 60)
    T.eq(epoch % 86400, 19 * 3600)
  end)
end)

T.describe("Util codes and names", function()
  T.it("normalizes join codes", function()
    T.eq(U.NormalizeCode("k7f3 q2zx-9amp"), "K7F3-Q2ZX-9AMP")
    T.eq(U.NormalizeCode("short"), nil)
  end)
  T.it("generates valid codes", function()
    local c = U.NewCode(function(n) return math.random(n) end)
    T.eq(U.NormalizeCode(c), c)
  end)
  T.it("full names", function()
    T.eq(U.FullName("Mira", "Realm"), "Mira-Realm")
    T.eq(U.FullName("Mira-Other", "Realm"), "Mira-Other")
    T.eq(U.ShortName("Mira-Other"), "Mira")
    T.eq(U.FullName("Mira-Argent Dawn", "Realm"), "Mira-ArgentDawn")
    T.eq(U.FullName("Mira-Azjol-Nerub", "Realm"), "Mira-AzjolNerub")
  end)
end)
