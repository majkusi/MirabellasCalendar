local ADDON, ns = ...
local L = ns.L
local U = ns.Util

local MC = LibStub("AceAddon-3.0"):NewAddon(ADDON,
  "AceEvent-3.0", "AceTimer-3.0", "AceConsole-3.0", "AceComm-3.0")
ns.MC = MC
_G.MirabellasCalendar = MC

MC.TITLE = "Mirabella's Calendar"
MC.COLOR = "ff66ccff"

local defaults = {
  profile = {
    language = "enUS",
    notify = { chat = true, popup = true, minimap = true, pulse = true, flash = true, sound = true, reminder = true },
    reminderMin = 15,
    timeMode = "realm", -- "realm" | "local"
    minimap = { angle = 215 },
  },
  global = {
    groups = {},   -- [groupId] = roster
    events = {},   -- [eventId] = event
    signups = {},  -- [occKey] = { [player] = entry }
    pending = {},  -- [groupId] = { [player] = { t, cl, lv } }  join requests
    pruned = {},   -- [eventId] = server time it was pruned
    left = {},     -- [groupId] = true  groups this account left
    chars = {},    -- [name] = { cl, lv, last, share }  this account's characters
    links = {},    -- [name] = { a = {[alt] = true}, ver, at, by }  alt claims (see Alts.lua)
    peers = {},    -- [name] = { t = server time last heard with the addon, g = {[groupId] = true} }
  },
  char = {
    seen = {},      -- [eventId] = true  already notified
    viewed = {},    -- [eventId] = true  opened in the calendar (stops the minimap pulse)
    answered = {},  -- [occKey] = true   popup dismissed
    reminded = {},  -- [occKey] = true
    requests = {},  -- [code] = server time of my join request
  },
}

------------------------------------------------------------------------
-- Tiny internal event bus (AceEvent allows one handler per event per
-- object, so game events and addon messages are fanned out from here).
------------------------------------------------------------------------
local handlers = {}

function MC:On(event, fn)
  if not handlers[event] then
    handlers[event] = {}
    if event:match("^[A-Z_]+$") and not event:match("^MC_") then
      self:RegisterEvent(event, "Dispatch")
    end
  end
  table.insert(handlers[event], fn)
end

function MC:Dispatch(event, ...)
  local list = handlers[event]
  if not list then return end
  for _, fn in ipairs(list) do
    local ok, err = pcall(fn, ...)
    if not ok then geterrorhandler()(err) end
  end
end

-- Internal messages ("MC_DATA_CHANGED", ...)
function MC:Fire(msg, ...)
  self:Dispatch(msg, ...)
end

------------------------------------------------------------------------
-- Identity and time
------------------------------------------------------------------------
function MC:Realm()
  local r = GetNormalizedRealmName and GetNormalizedRealmName()
  if not r or r == "" then r = (GetRealmName() or ""):gsub("[%s%-]", "") end
  return r
end

-- WoW: Forever: no realm names; characters are "First Last" instead.
function MC:Realmless()
  return self:Realm() == ""
end

function MC:Me()
  if not self.me then
    local name, second = UnitName("player")
    if self:Realmless() then
      -- On Forever UnitName's second value is the last name, not a realm.
      local full = (second and second ~= "") and (name .. " " .. second) or GetUnitName and GetUnitName("player", true)
      self.me = U.ForeverName(full) or name
      self:LearnName(self.me)
    else
      self.me = name .. "-" .. self:Realm()
    end
  end
  return self.me
end

-- Forever: first name -> full name, false when two people share the first name.
-- Lets a name that arrives without its last name be matched when unambiguous.
MC.fullByFirst = {}

function MC:LearnName(full)
  local first = full and full:match("^(%S+) ")
  if not first then return end
  local known = self.fullByFirst[first]
  if known == nil then
    self.fullByFirst[first] = full
  elseif known ~= full then
    self.fullByFirst[first] = false
  end
end

function MC:Full(name)
  if type(name) ~= "string" then return nil end
  if issecretvalue and issecretvalue(name) then return nil end
  if self:Realmless() then
    local n = U.ForeverName(name)
    if not n then return nil end
    if n:find(" ", 1, true) then
      self:LearnName(n)
    elseif self.fullByFirst[n] then
      n = self.fullByFirst[n]
    end
    return n
  end
  return U.FullName(name, self:Realm())
end

function MC:Now()
  return GetServerTime()
end

-- Realm wall clock minus UTC, in seconds (rounded to 15 minutes).
function MC:RealmOffset()
  local ct = C_DateAndTime.GetCurrentCalendarTime()
  local wall = (U.DayFromYMD(ct.year, ct.month, ct.monthDay) * 1440 + ct.hour * 60 + ct.minute) * 60
  local off = wall - GetServerTime()
  return math.floor(off / 900 + 0.5) * 900
end

function MC:Today()
  local ct = C_DateAndTime.GetCurrentCalendarTime()
  return U.DayFromYMD(ct.year, ct.month, ct.monthDay)
end

-- UTC epoch when an occurrence starts
function MC:OccStart(ev, day)
  return U.WallToEpoch(day, ev.startMin, self:RealmOffset())
end

local WEEKDAYS = { "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" }
local MONTHS = { "January", "February", "March", "April", "May", "June", "July",
  "August", "September", "October", "November", "December" }
MC.WEEKDAYS, MC.MONTHS = WEEKDAYS, MONTHS

-- "Thu 2026-12-10 20:00" in the user's chosen time mode
function MC:FormatOcc(ev, day, withDate)
  local d, minute = day, ev.startMin
  if self.db.profile.timeMode == "local" then
    local epoch = self:OccStart(ev, day)
    local t = date("*t", epoch)
    d = U.DayFromYMD(t.year, t.month, t.day)
    minute = t.hour * 60 + t.min
  end
  local s = U.FormatTime(minute)
  if withDate ~= false then
    s = L[WEEKDAYS[U.Weekday(d)]] .. " " .. U.FormatDate(d) .. " " .. s
  end
  return s
end

function MC:Print(msg, ...)
  if select("#", ...) > 0 then msg = msg:format(...) end
  DEFAULT_CHAT_FRAME:AddMessage("|c" .. self.COLOR .. "[" .. self.TITLE .. "]|r " .. msg)
end

function MC:Debug(...)
  if self.debug then self:Print("|cff888888" .. string.format(...) .. "|r") end
end

------------------------------------------------------------------------
-- Lifecycle
------------------------------------------------------------------------
function MC:OnInitialize()
  self.db = LibStub("AceDB-3.0"):New("MirabellasCalendarDB", defaults, true)
  ns.db = self.db
  self:RegisterChatCommand("mcal", "SlashCommand")
  self:RegisterChatCommand("mirabella", "SlashCommand")
  if ns.Options then ns.Options:Register() end
end

function MC:OnEnable()
  self:Me()
  ns.Alts:Init()
  ns.Groups:Init()
  ns.Comm:Init()
  ns.Notify:Init()
  ns.Reminders:Init()
  ns.Invite:Init()
  ns.Store:Prune()
  ns.Groups:PrunePeers()
  -- Give the client a moment to finish loading guild/channel data.
  self:ScheduleTimer(function() ns.Comm:Startup() end, 6)
end

function MC:SlashCommand(input)
  local cmd, rest = (input or ""):match("^%s*(%S*)%s*(.-)%s*$")
  cmd = cmd:lower()
  if cmd == "" or cmd == "show" then
    ns.UI.Main:Toggle()
  elseif cmd == "new" then
    ns.UI.Editor:Open()
  elseif cmd == "groups" then
    ns.UI.Groups:Open()
  elseif cmd == "join" and rest ~= "" then
    ns.Groups:RequestJoin(rest)
  elseif cmd == "config" or cmd == "options" then
    ns.Options:Open()
  elseif cmd == "sync" then
    ns.Comm:SyncAll(true)
    self:Print(L["Synchronizing..."])
  elseif cmd == "debug" and rest == "guild" then
    ns.Groups:PrintDiagnostics()
  elseif cmd == "debug" then
    self.debug = not self.debug
    self:Print("debug %s", self.debug and "on" or "off")
  else
    self:Print(L["Commands: /mcal (calendar), /mcal new, /mcal groups, /mcal join CODE, /mcal config, /mcal sync"])
  end
end
