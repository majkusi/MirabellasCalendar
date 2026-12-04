local T, ns = ...
local M, U = ns.Model, ns.Util

local function baseEvent(over)
  local ev = {
    id = "Mira-Realm:1:0001", g = "G:Guild", creator = "Mira-Realm", title = "Ony",
    cat = "raid", act = "onyxia", size = 40, caps = { tank = 4, heal = 10, dps = 26 },
    startDay = U.DayFromYMD(2026, 12, 10), startMin = 1200, dur = 180,
    ver = 1, at = 100, by = "Mira-Realm",
  }
  for k, v in pairs(over or {}) do ev[k] = v end
  return ev
end

local admins = { ["Officer-Realm"] = true }
local function isAdmin(n) return admins[n] == true end

T.describe("Model events", function()
  T.it("valid event passes", function()
    T.ok(M.ValidateEvent(baseEvent()))
  end)

  T.it("rejects bad fields", function()
    T.ok(not M.ValidateEvent(baseEvent({ startMin = 1440 })))
    T.ok(not M.ValidateEvent(baseEvent({ cat = "party" })))
    T.ok(not M.ValidateEvent(baseEvent({ rec = { type = "weekly", days = { [8] = true } } })))
    T.ok(not M.ValidateEvent(baseEvent({ title = string.rep("x", 65) })))
  end)

  T.it("creator can create and edit", function()
    local ev = baseEvent()
    T.ok(M.AcceptEvent(nil, ev, isAdmin))
    local v2 = baseEvent({ ver = 2, at = 200, title = "Ony 2" })
    T.ok(M.AcceptEvent(ev, v2, isAdmin))
  end)

  T.it("stranger cannot edit, officer can", function()
    local ev = baseEvent()
    local hack = baseEvent({ ver = 2, at = 200, by = "Random-Realm" })
    T.ok(not M.AcceptEvent(ev, hack, isAdmin))
    local off = baseEvent({ ver = 2, at = 200, by = "Officer-Realm" })
    T.ok(M.AcceptEvent(ev, off, isAdmin))
  end)

  T.it("creator cannot be changed and older versions lose", function()
    local ev = baseEvent({ ver = 3 })
    T.ok(not M.AcceptEvent(ev, baseEvent({ ver = 4, creator = "Officer-Realm", by = "Officer-Realm" }), isAdmin))
    T.ok(not M.AcceptEvent(ev, baseEvent({ ver = 2 }), isAdmin))
  end)

  T.it("tombstones are accepted from the creator", function()
    local ev = baseEvent()
    local del = { id = ev.id, g = ev.g, creator = ev.creator, ver = 2, at = 300, by = ev.creator, deleted = true }
    T.ok(M.AcceptEvent(ev, del, isAdmin))
  end)

  T.it("occurrence keys round-trip", function()
    local id, day = M.SplitOccKey(M.OccKey("Mira-Realm:1:0001", 20800))
    T.eq(id, "Mira-Realm:1:0001"); T.eq(day, 20800)
  end)
end)

T.describe("Model rosters", function()
  local function roster(over)
    local g = { id = "C:x", kind = "custom", name = "Friends", admins = { ["Mira-Realm"] = true },
      members = { ["Mira-Realm"] = true }, ver = 1, at = 1, by = "Mira-Realm", code = "K7F3-Q2ZX-9AMP" }
    for k, v in pairs(over or {}) do g[k] = v end
    return g
  end
  T.it("valid roster", function() T.ok(M.ValidateRoster(roster())) end)
  T.it("bad code rejected", function() T.ok(not M.ValidateRoster(roster({ code = "abc" }))) end)
  T.it("only admins update", function()
    local g = roster()
    local function adm(n) return g.admins[n] == true end
    T.ok(M.AcceptRoster(g, roster({ ver = 2, by = "Mira-Realm" }), adm))
    T.ok(not M.AcceptRoster(g, roster({ ver = 2, by = "Evil-Realm" }), adm))
  end)
end)
