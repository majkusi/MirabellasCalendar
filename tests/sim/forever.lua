-- Integration scenarios on a WoW: Forever-like world: no realm names,
-- characters are "First Last", and two characters may share a first name.
-- Usage (from repo root):  luajit tests/sim/forever.lua
package.path = "tests/sim/?.lua;" .. package.path
local World = require("world")
local W = World
W.realmless = true

local passed, failed = 0, 0
local function check(cond, msg)
  if cond then
    passed = passed + 1
    print("  ok   " .. msg)
  else
    failed = failed + 1
    print("  FAIL " .. msg)
  end
end
local function section(s) print("\n== " .. s) end
local function store(c) return c.ns.Store end
local function groups(c) return c.ns.Groups end
local function db(c) return c.MC.db.global end

local ZUG, PEW, HERRAH, SIDLUS = "Majkus Zug", "Majkus Pew", "Herrah Geddon", "Sidlus Maku"

------------------------------------------------------------------------
section("Names: first and last name, no realm")
-- An account that used 1.1.0 has a broken "Majkus-" entry.
local legacy = { global = { chars = { ["Majkus-"] = { cl = "MAGE", lv = 10, share = true, last = 0 } } } }
local zug = W:Login("Majkus", { surname = "Zug", guild = "Ananaski", rank = 0, class = "WARRIOR", db = legacy })
local herrah = W:Login("Herrah", { surname = "Geddon", guild = "Ananaski", rank = 4, class = "PRIEST" })
W:Login("Sidlus", { surname = "Maku", guild = "Ananaski", rank = 4, class = "ROGUE" })
W:Run(15)
check(zug.MC:Me() == ZUG, "identity is the full name: " .. tostring(zug.MC:Me()))
check(db(zug).chars["Majkus-"] == nil and db(zug).chars[ZUG] ~= nil, "the broken 1.1.0 entry was removed")
check(herrah.MC:Full("Herrah-Geddon") == HERRAH, "'First-Last' is read as 'First Last'")
check(herrah.MC:Full("Sidlus") == SIDLUS, "a first name alone is matched when only one person has it")
local gid = groups(zug):MyGuildId()
check(groups(herrah):IsAdmin(gid, ZUG), "Herrah sees Majkus Zug as an officer (guild master)")
check(not groups(zug):IsAdmin(gid, HERRAH), "Herrah is not an officer")

------------------------------------------------------------------------
section("Events and sign-ups between full names")
local day = zug.MC:Today() + 1
local ev = store(zug):SaveEvent({
  g = gid, title = "UBRS", cat = "dungeon", act = "ubrs", size = 10,
  caps = { tank = 2, heal = 2, dps = 6 }, startDay = day, startMin = 20 * 60, dur = 120,
})
W:Run(8)
check(store(herrah):Get(ev.id) ~= nil, "Herrah received the event")
local key = ev.id .. "@" .. day
store(herrah):SetSignup(key, "yes", "heal")
W:Run(6)
check(store(zug):Entries(key)[HERRAH] ~= nil, "Majkus Zug sees Herrah Geddon's sign-up")
check(store(herrah):SaveEvent({ title = "hijack" }, ev.id, true) == nil, "Herrah cannot edit the event")
check(store(zug):SaveEvent({ title = "UBRS 20:00" }, ev.id, true) ~= nil, "the creator can edit")
W:Run(6)
check(store(herrah):Get(ev.id).title == "UBRS 20:00", "Herrah accepted the creator's edit")

------------------------------------------------------------------------
section("Alts: Majkus Zug and Majkus Pew (same first name) on one account")
zug.ns.Alts:SetShared(ZUG, true)
local acct = zug:Logout()
W:Run(2)
local pew = W:Login("Majkus", { surname = "Pew", guild = "Ananaski", rank = 4, class = "MAGE", level = 10, db = acct })
W:Run(15)
check(pew.MC:Me() == PEW, "the second character has its own identity")
local chars = pew.ns.Alts:AccountChars()
check(#chars == 2, "the options list shows two different characters (" .. #chars .. ")")
pew.ns.Alts:SetShared(PEW, true)
acct = pew:Logout()
W:Run(2)
zug = W:Login("Majkus", { surname = "Zug", guild = "Ananaski", rank = 0, class = "WARRIOR", db = acct })
W:Run(20)
check(zug.ns.Alts:Status(PEW) == "ok", "the link is confirmed")
check(store(zug):SetSignup(key, "yes", "dps", nil, PEW), "Majkus Zug signs up Majkus Pew")
W:Run(8)
local e = store(herrah):Entries(key)
check(e[PEW] and e[PEW].by == ZUG, "Herrah accepted the alt sign-up")
local person
for _, p in ipairs(groups(herrah):Overview(gid).withAddon) do
  for _, c in ipairs(p.chars) do if c.name == ZUG then person = p end end
end
check(person and #person.chars == 2, "members overview: both Majkus characters are one person")

------------------------------------------------------------------------
section("A guest joins with a code; whispers use the full name")
groups(zug):GenerateCode(gid)
W:Run(5)
local grajoo = W:Login("Grajoo", { surname = "Theforsaken", class = "HUNTER" })
W:Run(12)
groups(grajoo):RequestJoin(groups(zug):Get(gid).code)
W:Run(8)
check(db(zug).pending[gid] and db(zug).pending[gid]["Grajoo Theforsaken"] ~= nil, "the request arrived")
groups(zug):AcceptJoin(gid, "Grajoo Theforsaken")
W:Run(20)
check(groups(grajoo):AmMember(gid), "Grajoo is a guest")
check(store(grajoo):Get(ev.id) ~= nil, "Grajoo synced the guild event")

------------------------------------------------------------------------
section("UI opens without errors")
local errorsBefore = #W.errors
pcall(function() zug.ns.UI.Main:Toggle() end)
pcall(function() zug.ns.UI.Detail:Open(ev.id, day) end)
pcall(function() zug.ns.UI.Groups:Open("members") end)
pcall(function() zug.ns.UI.Groups:Refresh() end)
pcall(function() zug.ns.UI.Groups:Open("group") end)
pcall(function() zug.ns.UI.Groups:Refresh() end)
pcall(function() zug.ns.Options:Open() end)
W:Run(2)
check(#W.errors == errorsBefore, "no Lua errors in the windows")
check(#W.errors == 0, "no Lua errors in any client (" .. #W.errors .. ")")
for _, err in ipairs(W.errors) do print("    " .. tostring(err)) end

print(string.format("\n%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
