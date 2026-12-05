-- Integration scenarios on the simulated world.
-- Usage (from repo root):  luajit tests/sim/run.lua
package.path = "tests/sim/?.lua;" .. package.path
local World = require("world")
local W = World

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
local function today(c) return c.MC:Today() end

local function findEvent(c, title)
  for _, ev in pairs(db(c).events) do
    if not ev.deleted and ev.title == title then return ev end
  end
end

------------------------------------------------------------------------
section("Login: Alice (GM) and Bob (member) in guild Ravens")
local alice = W:Login("Alice", { guild = "Ravens", rank = 0, class = "PRIEST" })
local bob = W:Login("Bob", { guild = "Ravens", rank = 3, class = "WARRIOR" })
W:Run(15)
local gid = groups(alice):MyGuildId()
check(gid == "G:Ravens-ArgentDawn", "guild group id " .. tostring(gid))
check(groups(bob):AmMember(gid), "Bob is a member of the guild group")
check(groups(alice):AmAdmin(gid) and not groups(bob):AmAdmin(gid), "Alice officer, Bob not")

------------------------------------------------------------------------
section("Alice creates a weekly Onyxia raid; Bob is notified")
local day = today(alice) + 1
local ev = store(alice):SaveEvent({
  g = gid, title = "Onyxia", cat = "raid", act = "onyxia", size = 40,
  caps = { tank = 2, heal = 10, dps = 28 }, startDay = day, startMin = 20 * 60, dur = 120,
  rec = { type = "weekly", interval = 1, endType = "never", days = {} },
})
check(ev ~= nil, "event saved locally")
W:Run(8)
local bobEv = findEvent(bob, "Onyxia")
check(bobEv ~= nil, "Bob received the event")
check(bob:ChatContains("New") and bob:ChatContains("Onyxia"), "Bob got a chat notification")
check(bob.ns.Notify:NewCount() == 1, "the event counts as new for Bob (minimap pulses)")
check((bob.flashed or 0) > 0, "Bob's taskbar icon flashed")
check(alice.ns.Notify:NewCount() == 0, "own events are never new for the creator")
bob.ns.UI.Main:Toggle()
check(bob.ns.Notify:NewCount() == 0, "opening the calendar clears the new marker")
bob.ns.UI.Main:Toggle()
local key = ev.id .. "@" .. day

------------------------------------------------------------------------
section("Bob signs up as tank; Alice sees it")
store(bob):SetSignup(key, "yes", "tank", "can bring flasks")
W:Run(5)
local e = store(alice):Entries(key)["Bob-ArgentDawn"]
check(e and e.s == "yes" and e.r == "tank", "Alice has Bob's sign-up")

------------------------------------------------------------------------
section("Bob cannot edit Alice's event (locally or by forging a message)")
check(store(bob):SaveEvent({ title = "HACK" }, ev.id, true) == nil, "local edit refused")
local forged = {}
for k, v in pairs(findEvent(bob, "Onyxia")) do forged[k] = v end
forged.title, forged.ver, forged.by, forged.at = "HACK", forged.ver + 5, "Bob-ArgentDawn", forged.at + 10
bob.ns.Comm:PublishEvent(forged)
W:Run(5)
check(findEvent(alice, "Onyxia") ~= nil and findEvent(alice, "HACK") == nil, "Alice rejected the forged edit")

------------------------------------------------------------------------
section("Alice generates a join code; Carol (no guild) requests to join")
groups(alice):GenerateCode(gid)
W:Run(5)
local code = groups(alice):Get(gid).code
check(code ~= nil, "code generated: " .. tostring(code))
check(groups(bob):Get(gid).code == code, "Bob got the roster with the code")
local carol = W:Login("Carol", { class = "MAGE" })
W:Run(12)
groups(carol):RequestJoin(code:lower():gsub("-", " "))
W:Run(10)
check(db(alice).pending[gid] and db(alice).pending[gid]["Carol-ArgentDawn"] ~= nil, "Alice sees Carol's request")
check(alice:ChatContains("asks to join"), "Alice was notified about the request")
check(not groups(carol):AmMember(gid), "Carol is not a member before acceptance")
check(findEvent(carol, "Onyxia") == nil, "Carol cannot see events before acceptance")

------------------------------------------------------------------------
section("Alice accepts Carol as a permanent guest")
groups(alice):AcceptJoin(gid, "Carol-ArgentDawn")
W:Run(15)
check(groups(carol):AmMember(gid), "Carol is now a member (guest)")
check(carol:ChatContains("You joined"), "Carol was told she joined")
check(groups(bob):Get(gid).guests["Carol-ArgentDawn"] == true, "Bob's roster lists Carol as a guest")
check(db(bob).pending[gid] == nil or db(bob).pending[gid]["Carol-ArgentDawn"] == nil, "pending request cleared for Bob")
check(findEvent(carol, "Onyxia") ~= nil, "Carol synced the existing event")
check(store(carol):Entries(key)["Bob-ArgentDawn"] ~= nil, "Carol synced Bob's sign-up")

------------------------------------------------------------------------
section("Carol (guest) signs up; guild members receive it via relay")
store(carol):SetSignup(key, "yes", "heal")
W:Run(10)
check(store(alice):Entries(key)["Carol-ArgentDawn"] ~= nil, "Alice has Carol's sign-up")
check(store(bob):Entries(key)["Carol-ArgentDawn"] ~= nil, "Bob has Carol's sign-up (relayed)")

------------------------------------------------------------------------
section("Creator offline: Bob learns about Alice's edit from Carol")
local bobDB = bob:Logout()
W:Run(2)
store(alice):SaveEvent({ title = "Onyxia v2" }, ev.id, true)
W:Run(6)
check(findEvent(carol, "Onyxia v2") ~= nil, "Carol got the edit")
alice:Logout()
W:Run(2)
bob = W:Login("Bob", { guild = "Ravens", rank = 3, class = "WARRIOR", db = bobDB })
W:Run(25)
check(findEvent(bob, "Onyxia v2") ~= nil, "Bob got the new version although the creator is offline")

------------------------------------------------------------------------
section("An officer (Frank) edits Alice's event while Alice is offline")
local frank = W:Login("Frank", { guild = "Ravens", rank = 1, class = "PALADIN" })
W:Run(20)
check(findEvent(frank, "Onyxia v2") ~= nil, "Frank synced on login")
local saved = store(frank):SaveEvent({ title = "Officer edit" }, ev.id, true)
check(saved ~= nil, "Frank may edit as officer")
W:Run(10)
check(findEvent(bob, "Officer edit") ~= nil, "Bob accepted the officer edit")
check(findEvent(carol, "Officer edit") ~= nil, "Carol (guest) accepted it via the officer snapshot")

------------------------------------------------------------------------
section("Custom group: Dave creates 'Friends', Erin joins with the code")
local dave = W:Login("Dave", { class = "ROGUE" })
local erin = W:Login("Erin", { guild = "Otherguild", rank = 2, class = "DRUID" })
W:Run(12)
local fid = groups(dave):CreateGroup("Friends")
W:Run(3)
local fcode = groups(dave):Get(fid).code
groups(erin):RequestJoin(fcode)
W:Run(10)
check(db(dave).pending[fid] and db(dave).pending[fid]["Erin-ArgentDawn"] ~= nil, "Dave sees Erin's request")
groups(dave):AcceptJoin(fid, "Erin-ArgentDawn")
W:Run(12)
check(groups(erin):AmMember(fid), "Erin joined Friends")
local dun = store(dave):SaveEvent({
  g = fid, title = "Deadmines", cat = "dungeon", act = "dm", size = 5,
  caps = { tank = 1, heal = 1, dps = 3 }, startDay = today(dave) + 2, startMin = 19 * 60, dur = 90,
})
W:Run(6)
check(findEvent(erin, "Deadmines") ~= nil, "Erin received the dungeon event")
check(findEvent(bob, "Deadmines") == nil, "Bob (not in Friends) did not get it")
local dkey = dun.id .. "@" .. dun.startDay

------------------------------------------------------------------------
section("Chat lockdown: messages are queued and sent later")
erin.lockdown = true
store(erin):SetSignup(dkey, "maybe", "heal")
W:Run(6)
check(store(dave):Entries(dkey)["Erin-ArgentDawn"] == nil, "nothing delivered during lockdown")
erin.lockdown = false
W:Run(8)
local ee = store(dave):Entries(dkey)["Erin-ArgentDawn"]
check(ee and ee.s == "maybe", "queued sign-up delivered after lockdown")

------------------------------------------------------------------------
section("Delete: Dave deletes the dungeon")
store(dave):DeleteEvent(dun.id)
W:Run(6)
check(store(erin):Get(dun.id) == nil, "Erin's copy is deleted")

------------------------------------------------------------------------
section("Reminder fires before an event Dave signed up for")
local soonMin = (dave.MC:RealmOffset() + (W.BASE_EPOCH + math.floor(W.now))) % 86400
soonMin = math.floor(soonMin / 60) + 10
local soon = store(dave):SaveEvent({
  g = fid, title = "Quick BG", cat = "bg", size = 0, caps = { tank = 0, heal = 0, dps = 0 },
  startDay = today(dave), startMin = soonMin, dur = 60,
})
store(dave):SetSignup(soon.id .. "@" .. soon.startDay, "yes", "dps")
W:Run(40, 0.25)
check(dave:ChatContains("Quick BG starts in"), "Dave got a reminder")

------------------------------------------------------------------------
section("Invite signed-up players")
store(erin):SetSignup(soon.id .. "@" .. soon.startDay, "yes", "heal")
W:Run(5)
dave.ns.Invite:Start(store(dave):Get(soon.id), soon.startDay)
check(dave.invited and dave.invited[1] == "Erin-ArgentDawn", "Erin was invited")

------------------------------------------------------------------------
section("Leaving a group")
groups(erin):Leave(fid)
W:Run(8)
check(not groups(erin):AmMember(fid), "Erin left")
check(groups(dave):Get(fid).members["Erin-ArgentDawn"] == nil, "Dave's roster removed Erin automatically")

------------------------------------------------------------------------
section("A lost message is recovered by the periodic sync")
W.dropAll = true
store(bob):SetSignup(key, "maybe", "dps")
W:Run(3)
W.dropAll = false
check(store(frank):Entries(key)["Bob-ArgentDawn"].s ~= "maybe", "Frank missed Bob's change (dropped)")
W:Run(400, 0.5)
check(store(frank):Entries(key)["Bob-ArgentDawn"].s == "maybe", "Frank has it after the periodic sync")
check(store(carol):Entries(key)["Bob-ArgentDawn"].s == "maybe", "Carol (guest) has it too")

------------------------------------------------------------------------
section("Declining a join request")
local gina = W:Login("Gina", { class = "HUNTER" })
W:Run(12)
groups(gina):RequestJoin(groups(dave):Get(fid).code)
W:Run(8)
check(db(dave).pending[fid] and db(dave).pending[fid]["Gina-ArgentDawn"] ~= nil, "Dave sees Gina's request")
groups(dave):DeclineJoin(fid, "Gina-ArgentDawn")
W:Run(6)
check(gina:ChatContains("was declined"), "Gina was told")
check(next(gina.MC.db.char.requests) == nil, "Gina's request is cleared")
check(not groups(gina):AmMember(fid), "Gina is not a member")

------------------------------------------------------------------------
section("An officer removes a guest")
groups(frank):RemoveMember(gid, "Carol-ArgentDawn")
W:Run(8)
check(not groups(carol):AmMember(gid), "Carol is no longer a member")
check(findEvent(carol, "Officer edit") == nil, "Carol's copy of the guild events is gone")
check(groups(bob):Get(gid).guests["Carol-ArgentDawn"] == nil, "Bob's roster no longer lists Carol")

------------------------------------------------------------------------
section("Guild master is an officer right after login (before the guild roster arrives)")
local hank = W:Login("Hank", { guild = "Wolves", rank = 0, class = "WARLOCK" })
local hgid = groups(hank):MyGuildId()
check(not groups(hank).ranksLoaded, "roster not loaded yet")
check(groups(hank):AmAdmin(hgid), "Hank (GM) is an officer immediately")
check(groups(hank):IsGuildMaster(hgid, hank.full), "Hank is recognized as guild master")
local fired = false
hank.MC:On("MC_GROUPS_CHANGED", function() fired = true end)
W:Run(3)
check(groups(hank).ranksLoaded and fired, "roster load refreshes open windows")
local diagOk = pcall(function() groups(hank):PrintDiagnostics() end)
check(diagOk and hank:ChatContains("officer=true"), "/mcal debug guild prints the diagnosis")

------------------------------------------------------------------------
section("Alts: Ivo (mage 34) and Ugo (warrior 60) share one account in Ravens")
local IVO, WARR = "Ivo-ArgentDawn", "Ugo-ArgentDawn"
local ivo = W:Login("Ivo", { guild = "Ravens", rank = 5, class = "MAGE", level = 34 })
W:Run(15)
ivo.ns.Alts:SetShared(IVO, true)
local acct = ivo:Logout()
W:Run(2)
local ugo = W:Login("Ugo", { guild = "Ravens", rank = 5, class = "WARRIOR", level = 60, db = acct })
W:Run(15)
check(ugo.ns.Alts:Info(IVO) and ugo.ns.Alts:Info(WARR), "both characters are on the account list")
check(ugo.ns.Alts:Status(IVO) == "shareme", "Ugo not ticked yet: asks to tick the current character")
ugo.ns.Alts:SetShared(WARR, true)
check(ugo.ns.Alts:Status(IVO) == "login", "Ivo still has to log in to confirm")
check(#ugo.ns.Alts:Mine() == 1, "not linked before Ivo confirms")
acct = ugo:Logout()
W:Run(2)
ivo = W:Login("Ivo", { guild = "Ravens", rank = 5, class = "MAGE", level = 34, db = acct })
W:Run(20)
check(ivo.ns.Alts:Status(WARR) == "ok", "after Ivo's login the link is confirmed")
check(#ivo.ns.Alts:Mine() == 2, "Ivo can sign up Ugo")
local okOpts = pcall(function() ivo.ns.Options:Open() end)
local optsTable = ivo.env.LibStub("AceConfigRegistry-3.0"):GetOptionsTable("MirabellasCalendar", "dialog", "Test-1.0")
local charRows = 0
for k in pairs(optsTable.args) do if k:match("^char%d") then charRows = charRows + 1 end end
check(okOpts and charRows == 2, "options list both characters (" .. charRows .. ")")

local bday = today(frank) + 1
local brd = store(frank):SaveEvent({
  g = gid, title = "BRD run", cat = "dungeon", act = "brd", size = 5,
  caps = { tank = 1, heal = 1, dps = 3 }, startDay = bday, startMin = 21 * 60, dur = 120,
})
W:Run(8)
local bkey = brd.id .. "@" .. bday
check(findEvent(ivo, "BRD run") ~= nil, "Ivo received the BRD event")
store(ivo):SetSignup(bkey, "yes", "dps")
W:Run(6)
check(store(frank):Entries(bkey)[IVO] and store(frank):Entries(bkey)[IVO].s == "yes", "Ivo first signed up himself")
local okDetail = pcall(function() ivo.ns.UI.Detail:Open(brd.id, bday) end)
check(okDetail, "event window with 'Sign up as' opens")
check(store(ivo):SetSignup(bkey, "yes", "tank", "on my warrior", WARR), "Ivo signs up Ugo as tank")
W:Run(10)
for _, c in ipairs({ frank, bob }) do
  local be = store(c):Entries(bkey)
  check(be[WARR] and be[WARR].s == "yes" and be[WARR].by == IVO and be[WARR].c == "WARRIOR",
    c.name .. " accepted Ugo's sign-up written by Ivo")
  check(be[IVO] and be[IVO].w == true, c.name .. ": Ivo's own spot was withdrawn (one spot per person)")
  local res = c.ns.Signups.Compute(be, brd.caps, brd.size)
  check(#res.roles.tank == 1 and res.roles.tank[1].name == WARR and #res.no == 0,
    c.name .. " lists Ugo as tank and does not show Ivo as declined")
end
local who = store(ivo):MyEntry(bkey)
check(who == WARR, "Ivo's calendar shows him as signed up (as Ugo)")
check((function()
  local _, list = store(ivo):Unanswered(14)
  for _, o in ipairs(list) do if o.key == bkey then return false end end
  return true
end)(), "the event no longer waits for Ivo's answer")
check(not store(ivo):SetSignup(bkey, "yes", "dps", nil, "Bob-ArgentDawn"), "Ivo cannot sign up someone else's character")

section("Organizer menu: change role, mark as signed up, remove from the list")
local D = frank.ns.UI.Detail
local fe = store(frank):Entries(bkey)
check(not D._playerText({ name = WARR, e = fe[WARR] }):find("changed by organizer", 1, true),
  "an alt's sign-up has no 'changed by organizer' note")
store(bob):SetSignup(bkey, "yes", "tank")
W:Run(6)
local res = frank.ns.Signups.Compute(store(frank):Entries(bkey), brd.caps, brd.size)
check(#res.bench == 1 and res.bench[1].name == "Bob-ArgentDawn", "Bob is on the bench (tank spot taken)")
-- Use the menu the way the game does: capture the native context menu
local captured
frank.env.MenuUtil = { CreateContextMenu = function(_, gen) captured = gen end }
local function newDesc()
  local d = { buttons = {} }
  function d:CreateTitle(t) self.title = t end
  function d:CreateButton(t, fn)
    local b = newDesc(); b.text = t; b.fn = fn
    self.buttons[#self.buttons + 1] = b
    return b
  end
  return d
end
D:ShowPlayerMenu(nil, D._playerActions(bkey, { name = "Bob-ArgentDawn", e = store(frank):Entries(bkey)["Bob-ArgentDawn"] }))
local root = newDesc()
captured(nil, root)
local roleMenu
for _, b in ipairs(root.buttons) do if b.text == "Change role" then roleMenu = b end end
check(root.title == "Bob" and roleMenu and #roleMenu.buttons == 3, "menu: title and Change role with 3 roles")
for _, b in ipairs(roleMenu.buttons) do if b.text == "DPS" then b.fn() end end
W:Run(6)
res = bob.ns.Signups.Compute(store(bob):Entries(bkey), brd.caps, brd.size)
local bobDps = false
for _, p in ipairs(res.roles.dps) do if p.name == "Bob-ArgentDawn" then bobDps = true end end
check(bobDps and #res.bench == 0, "changing Bob's role to DPS moved him off the bench (Bob sees it too)")
local be = store(frank):Entries(bkey)["Bob-ArgentDawn"]
check(D._playerText({ name = "Bob-ArgentDawn", e = be }):find("changed by organizer", 1, true) ~= nil,
  "Bob's line notes the organizer's change")
store(bob):SetSignup(bkey, "maybe", "dps")
W:Run(6)
D:ShowPlayerMenu(nil, D._playerActions(bkey, { name = "Bob-ArgentDawn", e = store(frank):Entries(bkey)["Bob-ArgentDawn"] }))
root = newDesc()
captured(nil, root)
for _, b in ipairs(root.buttons) do if b.text == "Mark as signed up" then b.fn() end end
W:Run(6)
check(store(bob):Entries(bkey)["Bob-ArgentDawn"].s == "yes", "Mark as signed up")
D:ShowPlayerMenu(nil, D._playerActions(bkey, { name = "Bob-ArgentDawn", e = store(frank):Entries(bkey)["Bob-ArgentDawn"] }))
root = newDesc()
captured(nil, root)
for _, b in ipairs(root.buttons) do if b.text == "Remove from the list" then b.fn() end end
W:Run(6)
res = bob.ns.Signups.Compute(store(bob):Entries(bkey), brd.caps, brd.size)
check(bob.ns.Signups.PlayerState(res, "Bob-ArgentDawn") == nil and #res.no == 0,
  "Remove from the list: Bob is gone, not shown as declined")
frank.env.MenuUtil = nil
local okWin = pcall(function()
  D:ShowPlayerMenu(nil, D._playerActions(bkey, { name = WARR, e = store(frank):Entries(bkey)[WARR] }))
end)
check(okWin, "without the native menu a small window opens instead")
local okOpen = pcall(function() D:Open(brd.id, bday) end)
check(okOpen, "event window with the clickable roster opens")

section("Alts: forged links are rejected")
local now = bob.MC:Now()
db(bob).links["Bob-ArgentDawn"] = { a = { ["Frank-ArgentDawn"] = true }, ver = 1, at = now, by = "Bob-ArgentDawn" }
bob.ns.Comm:PublishClaims(gid, { ["Bob-ArgentDawn"] = true })
bob.ns.Comm:Publish(gid, { t = "SIGS", g = gid, s = { [bkey] = {
  ["Frank-ArgentDawn"] = { s = "yes", r = "dps", t = now, by = "Bob-ArgentDawn" } } } })
W:Run(8)
check(store(frank):Entries(bkey)["Frank-ArgentDawn"] == nil, "Bob's one-sided claim does not let him sign up Frank")
check(not frank.ns.Alts:Linked("Bob-ArgentDawn", "Frank-ArgentDawn"), "a link needs both characters")
db(bob).links["Bob-ArgentDawn"] = nil
local fakeIvo = { a = { ["Bob-ArgentDawn"] = true }, ver = 99, at = now + 10, by = IVO }
bob.ns.Comm:Publish(gid, { t = "ALTS", g = gid, a = { [IVO] = fakeIvo } })
W:Run(6)
check(db(ivo).links[IVO].ver ~= 99, "Ivo ignores claims about his own characters from others")
check(db(frank).links[IVO].ver ~= 99 and frank.ns.Alts:Linked(IVO, WARR),
  "Frank keeps Ivo's claim heard from Ivo himself over Bob's forged copy")

section("Alts: a member who logs in later gets the alt sign-up from others")
ivo:Logout()
W.guilds.Ravens.members["Zed-ArgentDawn"] = { rank = 6, class = "ROGUE" } -- no addon
W:Run(2)
local jan = W:Login("Jan", { guild = "Ravens", rank = 5, class = "SHAMAN" })
W:Run(30)
local je = store(jan):Entries(bkey)
check(je[WARR] and je[WARR].by == IVO, "Jan has Ugo's sign-up although Ivo is offline")
check(jan.ns.Alts:Linked(IVO, WARR), "Jan got both claims through sync")

section("Members overview: who has the addon, alts on one line")
check(db(jan).peers[IVO] ~= nil, "Jan knows Ivo has the addon although Ivo was offline (SEEN from others)")
local ov = groups(jan):Overview(gid)
local ivoPerson, frankPerson
for _, p in ipairs(ov.withAddon) do
  local names = {}
  for _, c in ipairs(p.chars) do names[c.name] = true end
  if names[IVO] then ivoPerson = p end
  if names["Frank-ArgentDawn"] then frankPerson = p end
end
check(ivoPerson and #ivoPerson.chars == 2 and ivoPerson.chars[1].name == WARR,
  "Ivo and Ugo are one person, the level 60 character first")
check(ivoPerson and not ivoPerson.online and ivoPerson.seen ~= nil, "offline person shows when they were last seen")
check(frankPerson and frankPerson.online and frankPerson.chars[1].officer, "Frank: online, officer")
local zed
for _, c in ipairs(ov.without) do if c.name == "Zed-ArgentDawn" then zed = c end end
check(zed ~= nil and zed.cl == "ROGUE", "Zed (no addon) is listed without the addon")
local inWith = false
for _, p in ipairs(ov.withAddon) do for _, c in ipairs(p.chars) do if c.name == "Zed-ArgentDawn" then inWith = true end end end
check(not inWith, "Zed is not counted as having the addon")
check(pcall(function() jan.ns.UI.Groups:Open("members") end), "Members tab opens")

section("Alts: a guest's confirmed alt is accepted automatically")
local KIRA, KIRBY = "Kira-ArgentDawn", "Kirby-ArgentDawn"
local kira = W:Login("Kira", { class = "HUNTER" })
W:Run(12)
groups(kira):RequestJoin(groups(frank):Get(gid).code)
W:Run(8)
groups(frank):AcceptJoin(gid, KIRA)
W:Run(12)
check(groups(kira):AmMember(gid), "Kira is a guest")
kira.ns.Alts:SetShared(KIRA, true)
local kacct = kira:Logout()
W:Run(2)
local kirby = W:Login("Kirby", { class = "PRIEST", level = 20, db = kacct })
W:Run(12)
check(not groups(kirby):AmMember(gid), "Kirby is not a guest yet")
kirby.ns.Alts:SetShared(KIRBY, true)
kacct = kirby:Logout()
W:Run(2)
kira = W:Login("Kira", { class = "HUNTER", db = kacct })
W:Run(40)
check(groups(frank):Get(gid).guests[KIRBY] == true, "Frank (officer) added Kirby as a guest automatically")
check(frank:ChatContains("as an alt of Kira"), "Frank was told why")
kacct = kira:Logout()
W:Run(2)
kirby = W:Login("Kirby", { class = "PRIEST", level = 20, db = kacct })
W:Run(25)
check(groups(kirby):AmMember(gid), "Kirby is a member now")
check((function()
  for _, o in ipairs(store(kirby):Occurrences(bday, bday)) do if o.ev.title == "BRD run" then return true end end
end)() == true, "Kirby sees the guild events")
groups(frank):RemoveMember(gid, KIRBY)
W:Run(30)
check(groups(frank):Get(gid).guests[KIRBY] == nil, "an officer can still remove the alt; it is not re-added")
check(not groups(kirby):AmMember(gid), "Kirby is no longer a member")
kirby:Logout()

------------------------------------------------------------------------
section("UI smoke test (every window opens and renders without Lua errors)")
local errorsBefore = #W.errors
local function ui(c, what, fn)
  local ok, err = pcall(fn)
  if not ok then W:Error(c, what .. ": " .. tostring(err)) end
end
local U = frank.ns.UI
ui(frank, "main", function() U.Main:Toggle(); U.Main:ShiftMonth(1); U.Main:GoToday() end)
ui(frank, "editor new", function() U.Editor:Open(nil, today(frank) + 3) end)
local function itemTexts(dd)
  local out = {}
  for _, it in ipairs(dd.pullout.items) do out[#out + 1] = it.type .. "=" .. (it.text:GetText() or "") end
  return out
end
ui(frank, "editor dungeon sections", function()
  local w = U.Editor.widgets
  w.cat:Fire("OnValueChanged", "dungeon")
  local items = itemTexts(w.act)
  local firstHeader, levelHeader, ubrs, rfc
  for i, t in ipairs(items) do
    if t:find("Header=.*Endgame") then firstHeader = i end
    if t:find("Header=.*Leveling") then levelHeader = i end
    if t:find("Upper Blackrock Spire") then ubrs = i end
    if t:find("Ragefire Chasm") then rfc = i end
  end
  check(firstHeader == 1 and ubrs and levelHeader and ubrs < levelHeader and rfc > levelHeader,
    "dungeon list: Endgame header, endgame dungeons, then Leveling header")
  w.act:Fire("OnValueChanged", "ubrs")
  check(w.size:GetValue() == 10, "choosing UBRS sets 10 players")
  w.cat:Fire("OnValueChanged", "pvp")
  check(w.size:GetValue() == 10 and w.act:GetValue() == "pvp" and w.title:GetText() == "PvP event",
    "choosing PvP presets a 10-player PvP event")
end)
ui(frank, "editor edit", function() U.Editor:Open(ev.id) end)
ui(frank, "detail", function() U.Detail:Open(ev.id, day) end)
ui(frank, "detail refresh", function() U.Detail:Refresh() end)
ui(frank, "groups", function() U.Groups:Open() end)
ui(frank, "options", function() frank.ns.Options:Open() end)
ui(frank, "confirm", function() U.Detail:Confirm("Sure?", function() end) end)
ui(frank, "popup", function()
  frank.ns.Notify:QueuePopup({ kind = "new", o = { ev = store(frank):Get(ev.id), day = day, key = key } })
end)
ui(frank, "link", function() frank.ns.Notify:HandleLink("addon:MirabellasCalendar:open:" .. ev.id .. ":" .. day) end)
ui(frank, "language", function() frank.MC.db.profile.language = "plPL"; U.RequestRefresh() end)
W:Run(2)
ui(frank, "editor pl", function() U.Editor:Open(nil, today(frank)) end)
ui(dave, "groups custom", function() dave.ns.UI.Groups:Open() end)
check(#W.errors == errorsBefore, "UI opened without errors")

------------------------------------------------------------------------
print(string.format("\nTraffic: %s", (function()
  local t = {}
  for _, c in ipairs(W.clients) do t[#t + 1] = c.name .. "=" .. (c.sent or 0) end
  return table.concat(t, " ")
end)()))
check(#W.errors == 0, "no Lua errors in any client (" .. #W.errors .. ")")
print(string.format("\n%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)

