local T, ns = ...
local S = ns.Signups

local function e(s, r, t, by) return { s = s, r = r, t = t, by = by or "x" } end

T.describe("Signups", function()
  T.it("merge is last-write-wins", function()
    local entries = {}
    T.ok(S.Merge(entries, "A", e("yes", "tank", 10, "A")))
    T.ok(not S.Merge(entries, "A", e("no", "tank", 9, "A")), "older must lose")
    T.ok(S.Merge(entries, "A", e("maybe", "tank", 11, "A")))
    T.eq(entries.A.s, "maybe")
  end)

  T.it("rejects malformed entries", function()
    local entries = {}
    T.ok(not S.Merge(entries, "A", { s = "lol", t = 1, by = "A" }))
    T.ok(not S.Merge(entries, "A", { s = "yes", r = "healer", t = 1, by = "A" }))
    T.ok(not S.Merge(entries, "A", { s = "yes", t = "1", by = "A" }))
  end)

  T.it("role caps push late sign-ups to the bench", function()
    local entries = {
      A = e("yes", "tank", 1), B = e("yes", "tank", 2), C = e("yes", "tank", 3),
      D = e("yes", "heal", 4), E = e("maybe", "dps", 5), F = e("no", "dps", 6),
    }
    local res = S.Compute(entries, { tank = 2, heal = 0, dps = 3 }, 10)
    T.eq(#res.roles.tank, 2)
    T.eq(res.roles.tank[1].name, "A")
    T.eq(res.bench[1].name, "C")
    T.eq(#res.roles.heal, 1)
    T.eq(#res.maybe, 1)
    T.eq(#res.no, 1)
    T.eq(res.confirmed, 3)
    T.eq(S.PlayerState(res, "C"), "bench")
    T.eq(S.PlayerState(res, "A"), "confirmed")
  end)

  T.it("total size limit benches overflow", function()
    local entries = { A = e("yes", "dps", 1), B = e("yes", "dps", 2), C = e("yes", "dps", 3) }
    local res = S.Compute(entries, {}, 2)
    T.eq(res.confirmed, 2)
    T.eq(res.bench[1].name, "C")
  end)

  T.it("fingerprint changes when an entry changes", function()
    local entries = { A = e("yes", "dps", 1) }
    local f1 = S.Fingerprint(entries)
    entries.A = e("no", "dps", 2)
    T.ok(f1 ~= S.Fingerprint(entries))
  end)
end)

T.describe("Signups: withdrawn entries", function()
  T.it("withdrawn must be a 'no' entry", function()
    T.ok(S.ValidEntry({ s = "no", w = true, t = 1, by = "A" }))
    T.ok(not S.ValidEntry({ s = "yes", w = true, t = 1, by = "A" }))
    T.ok(not S.ValidEntry({ s = "no", w = 1, t = 1, by = "A" }))
  end)
  T.it("withdrawn entries are hidden from every list", function()
    local res = S.Compute({
      Mage = { s = "no", w = true, r = "dps", t = 1, by = "Mage" },
      Warrior = { s = "yes", r = "tank", t = 2, by = "Mage" },
    }, {}, 5)
    T.eq(#res.roles.tank, 1)
    T.eq(#res.no, 0)
    T.eq(S.PlayerState(res, "Mage"), nil)
  end)
end)
