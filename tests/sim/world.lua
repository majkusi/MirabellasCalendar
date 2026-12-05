-- A tiny simulated WoW world for integration tests. Every client gets its own
-- global environment and loads the REAL addon + bundled Ace libraries; the
-- mock API below delivers addon messages between clients (GUILD / WHISPER /
-- CHANNEL), runs timers and OnUpdate scripts on a virtual clock.
local ADDON = "MirabellasCalendar"
local ADDON_DIR = "MirabellasCalendar/"
local REALM, REALM_NORM = "Argent Dawn", "ArgentDawn"
local REALM_OFFSET = 3600 -- realm wall clock = UTC + 1h

local World = { clients = {}, now = 0, timers = {}, queue = {}, guilds = {}, channels = {}, errors = {} }
World.__index = World

-- Server epoch at virtual time 0: 2026-12-04 10:00 UTC
local function dayNumber(y, m, d)
  if m <= 2 then y = y - 1 end
  local era = math.floor(y / 400)
  local yoe = y - era * 400
  local doy = math.floor((153 * ((m + 9) % 12) + 2) / 5) + d - 1
  local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
  return era * 146097 + doe - 719468
end
World.BASE_EPOCH = dayNumber(2026, 12, 4) * 86400 + 10 * 3600

------------------------------------------------------------------------
-- File loading
------------------------------------------------------------------------
local function readFile(path)
  local f = assert(io.open(path, "r"), "cannot open " .. path)
  local s = f:read("*a")
  f:close()
  return s
end

local function dirOf(path) return path:match("^(.*/)") or "" end

local function xmlFiles(path, out)
  local base = dirOf(path)
  local xml = readFile(path):gsub("<!%-%-.-%-%->", "")
  for tag, file in xml:gmatch('<(%a+)%s+file="([^"]+)"') do
    local p = base .. file:gsub("\\", "/")
    if tag == "Script" then out[#out + 1] = p
    elseif tag == "Include" then xmlFiles(p, out) end
  end
  return out
end

local function tocFiles()
  local out = {}
  for line in readFile(ADDON_DIR .. ADDON .. "_Forever.toc"):gmatch("[^\r\n]+") do
    line = line:gsub("^%s+", ""):gsub("%s+$", "")
    if line ~= "" and not line:match("^#") then
      local p = ADDON_DIR .. line:gsub("\\", "/")
      if p:match("%.xml$") then xmlFiles(p, out) else out[#out + 1] = p end
    end
  end
  return out
end
World.FILES = tocFiles()

------------------------------------------------------------------------
-- Mock frames
------------------------------------------------------------------------
local FrameMethods = {}
local FrameMT = {
  __index = function(_, k)
    if FrameMethods[k] then return FrameMethods[k] end
    if type(k) == "string" and k:match("^%u") then
      if k:match("^Create") then
        return function(self) return World.NewFrame(rawget(self, "_client")) end
      elseif k == "GetText" then
        return function(self) return rawget(self, "_text") or "" end
      elseif k:match("^Get.*Texture$") or k:match("^Get.*FontString$") or k:match("^GetParent")
        or k:match("^Get.*Frame$") or k:match("^Get.*Object$") then
        return function(self) return World.NewFrame(rawget(self, "_client")) end
      elseif k:match("^Get") or k:match("^Num") then
        return function() return 0 end
      elseif k:match("^Is") or k:match("^Has") or k:match("^Can") then
        return function() return false end
      end
      return function() end
    end
  end,
}

function FrameMethods:SetText(t) rawset(self, "_text", t ~= nil and tostring(t) or nil) end
function FrameMethods:SetFormattedText(fmt, ...) self:SetText(string.format(fmt, ...)) end
function FrameMethods:SetScript(name, fn) self._scripts[name] = fn end
function FrameMethods:GetScript(name) return self._scripts[name] end
function FrameMethods:HookScript(name, fn)
  local old = self._scripts[name]
  self._scripts[name] = function(...) if old then old(...) end fn(...) end
end
function FrameMethods:RegisterEvent(e) self._events[e] = true end
function FrameMethods:UnregisterEvent(e) self._events[e] = nil end
function FrameMethods:UnregisterAllEvents() self._events = {} end
function FrameMethods:IsEventRegistered(e) return self._events[e] == true end
function FrameMethods:Show()
  if self._shown then return end
  self._shown = true
  if self._scripts.OnShow then self._scripts.OnShow(self) end
end
function FrameMethods:Hide()
  if not self._shown then return end
  self._shown = false
  if self._scripts.OnHide then self._scripts.OnHide(self) end
end
function FrameMethods:IsShown() return self._shown end
function FrameMethods:IsVisible() return self._shown end
function FrameMethods:SetShown(v) if v then self:Show() else self:Hide() end end
function FrameMethods:GetName() return self._name end
function FrameMethods:GetChildren() end
function FrameMethods:GetRegions() end
function FrameMethods:GetWidth() return 140 end
function FrameMethods:GetHeight() return 140 end

function World.NewFrame(client, name)
  local f = setmetatable({ _scripts = {}, _events = {}, _shown = true, _client = client, _name = name }, FrameMT)
  if client then
    client.frames[#client.frames + 1] = f
    if name then client.env[name] = f end
  end
  return f
end

------------------------------------------------------------------------
-- Clients
------------------------------------------------------------------------
local Client = {}
Client.__index = Client

-- On a realmless world (WoW: Forever) only the full "First Last" reaches someone.
function World:FindOnline(name)
  for _, c in ipairs(self.clients) do
    if c.online and (c.full == name or (not self.realmless and c.name == name)) then return c end
  end
end

function World:Fire(client, event, ...)
  for _, f in ipairs(client.frames) do
    if f._events[event] and f._scripts.OnEvent then
      local ok, err = pcall(f._scripts.OnEvent, f, event, ...)
      if not ok then self:Error(client, err) end
    end
  end
end

function World:Error(client, err)
  local msg = string.format("[%s] %s", client and client.name or "?", tostring(err))
  self.errors[#self.errors + 1] = msg
  print("ERROR " .. msg)
end

-- opts: { guild = "Ravens", rank = 0..9, class = "WARRIOR", db = savedVariables,
--         surname = "Pew" (realmless worlds) }
function World:Login(name, opts)
  opts = opts or {}
  local full = self.realmless and (name .. " " .. (opts.surname or "Doe")) or (name .. "-" .. REALM_NORM)
  local c = setmetatable({
    world = self, name = name, surname = self.realmless and (opts.surname or "Doe") or nil,
    full = full, online = true,
    frames = {}, chat = {}, chanIds = {}, nextChan = 1, lockdown = false,
    guild = opts.guild, rank = opts.rank or 5, class = opts.class or "WARRIOR", level = opts.level or 60,
  }, Client)
  for i, old in ipairs(self.clients) do
    if old.full == full then table.remove(self.clients, i) break end
  end
  self.clients[#self.clients + 1] = c
  if c.guild then
    local g = self.guilds[c.guild] or { members = {} }
    self.guilds[c.guild] = g
    g.members[c.full] = { rank = c.rank, class = c.class, level = c.level }
  end

  -- Template-created child frames (e.g. "AceGUI30DropDown1Middle") appear on demand.
  local env
  env = setmetatable({}, { __index = function(t, k)
    local v = _G[k]
    if v ~= nil then return v end
    if type(k) == "string" and k:match("^%u%w*%d%w*%u%l+$") then
      local f = World.NewFrame(c, k)
      rawset(t, k, f)
      return f
    end
  end })
  env._G = env
  c.env = env
  self:InstallAPI(c, env)
  env.MirabellasCalendarDB = opts.db

  c.ns = {}
  for _, path in ipairs(World.FILES) do
    local chunk = assert(loadfile(path))
    setfenv(chunk, env)
    local ok, err = pcall(chunk, ADDON, c.ns)
    if not ok then self:Error(c, path .. ": " .. tostring(err)) end
  end
  self:Fire(c, "ADDON_LOADED", ADDON)
  c.loggedIn = true
  self:Fire(c, "PLAYER_LOGIN")
  self:Fire(c, "PLAYER_ENTERING_WORLD", true, false)
  c.MC = c.ns.MC
  return c
end

-- Logs out and returns the SavedVariables to pass to the next Login.
function Client:Logout()
  self:Fire("PLAYER_LOGOUT")
  self.online = false
  for name in pairs(self.chanIds) do
    if self.world.channels[name] then self.world.channels[name][self] = nil end
  end
  return self.env.MirabellasCalendarDB
end

function Client:Fire(event, ...) self.world:Fire(self, event, ...) end

function Client:ChatContains(pattern)
  for _, line in ipairs(self.chat) do
    if line:find(pattern, 1, true) then return true end
  end
  return false
end

------------------------------------------------------------------------
-- Message transport
------------------------------------------------------------------------
local RESULT = { Success = 0, AddonMessageThrottle = 3, NotInGuild = 10, AddOnMessageLockdown = 11, TargetOffline = 12,
  InvalidPrefix = 1, InvalidMessage = 2, InvalidChatType = 4, NotInGroup = 5, TargetRequired = 6,
  InvalidChannel = 7, ChannelThrottle = 8, GeneralError = 9 }

function World:Send(from, prefix, text, chatType, target)
  if from.lockdown then return RESULT.AddOnMessageLockdown end
  assert(#text <= 255, "addon message too long: " .. #text)
  if self.dropAll then return RESULT.Success end -- simulate messages lost in transit
  local recipients, channelName = {}, nil
  if chatType == "GUILD" then
    if not from.guild then return RESULT.NotInGuild end
    for _, c in ipairs(self.clients) do
      if c.online and c ~= from and c.guild == from.guild then recipients[#recipients + 1] = c end
    end
  elseif chatType == "WHISPER" then
    local c = self:FindOnline(target)
    if not c then return RESULT.TargetOffline end
    recipients[1] = c
  elseif chatType == "CHANNEL" then
    for name, id in pairs(from.chanIds) do
      if tostring(id) == tostring(target) then channelName = name end
    end
    if not channelName then return RESULT.InvalidChannel end
    for c in pairs(self.channels[channelName] or {}) do
      if c.online and c ~= from then recipients[#recipients + 1] = c end
    end
  else
    return RESULT.InvalidChatType
  end
  for _, c in ipairs(recipients) do
    self.queue[#self.queue + 1] = {
      at = self.now + 0.05, to = c,
      args = { prefix, text, chatType, self.realmless and from.full or from.name, c.name, 0, 0, channelName or "", 0 },
    }
  end
  from.sent = (from.sent or 0) + 1
  return RESULT.Success
end

------------------------------------------------------------------------
-- Virtual clock
------------------------------------------------------------------------
function World:After(client, delay, fn)
  self.timers[#self.timers + 1] = { at = self.now + math.max(delay or 0, 0.01), fn = fn, client = client }
end

function World:Run(seconds, step)
  step = step or 0.05
  local stop = self.now + seconds
  while self.now < stop do
    self.now = self.now + step
    -- deliver messages
    local q = self.queue
    self.queue = {}
    for _, m in ipairs(q) do
      if m.at <= self.now then
        if m.to.online then self:Fire(m.to, "CHAT_MSG_ADDON", unpack(m.args)) end
      else
        self.queue[#self.queue + 1] = m
      end
    end
    -- timers
    local due = {}
    local keep = {}
    for _, t in ipairs(self.timers) do
      if t.at <= self.now then due[#due + 1] = t else keep[#keep + 1] = t end
    end
    self.timers = keep
    table.sort(due, function(a, b) return a.at < b.at end)
    for _, t in ipairs(due) do
      if t.client.online then
        local ok, err = pcall(t.fn)
        if not ok then self:Error(t.client, err) end
      end
    end
    -- OnUpdate
    for _, c in ipairs(self.clients) do
      if c.online then
        for _, f in ipairs(c.frames) do
          if f._shown and f._scripts.OnUpdate then
            local ok, err = pcall(f._scripts.OnUpdate, f, step)
            if not ok then self:Error(c, err) end
          end
        end
      end
    end
  end
end

------------------------------------------------------------------------
-- Mock WoW API (per client)
------------------------------------------------------------------------
function World:InstallAPI(c, env)
  local world = self
  local function serverTime() return world.BASE_EPOCH + math.floor(world.now) end

  -- Lua extensions
  env.strtrim = function(s) return (s or ""):match("^%s*(.-)%s*$") end
  env.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
  env.tinsert, env.tremove = table.insert, table.remove
  env.strsplit = function(sep, s, limit)
    local out, pos = {}, 1
    while true do
      if limit and #out == limit - 1 then out[#out + 1] = s:sub(pos) break end
      local a, b = s:find(sep, pos, true)
      if not a then out[#out + 1] = s:sub(pos) break end
      out[#out + 1] = s:sub(pos, a - 1)
      pos = b + 1
    end
    return unpack(out)
  end
  env.strjoin = function(sep, ...) return table.concat({ ... }, sep) end
  env.strmatch, env.strfind, env.strsub, env.strlen = string.match, string.find, string.sub, string.len
  env.strbyte, env.strchar, env.strrep, env.format, env.gsub = string.byte, string.char, string.rep, string.format, string.gsub
  env.strlower, env.strupper = string.lower, string.upper
  env.strlenutf8 = string.len
  env.tostringall = function(...)
    local t = { ... }
    for i = 1, select("#", ...) do t[i] = tostring(t[i]) end
    return unpack(t, 1, select("#", ...))
  end
  env.date = os.date
  env.time = os.time
  env.debugstack = function() return "" end
  env.geterrorhandler = function() return function(e) world:Error(c, e) end end
  env.seterrorhandler = function() end
  env.securecallfunction = function(f, ...) return f(...) end
  env.securecall = function(f, ...) if type(f) == "function" then return f(...) end end
  env.hooksecurefunc = function(a, b, cfn)
    local tbl, name, fn = a, b, cfn
    if type(a) == "string" then tbl, name, fn = env, a, b end
    local orig = tbl[name]
    tbl[name] = function(...)
      local r = { orig(...) }
      fn(...)
      return unpack(r)
    end
  end
  env.issecretvalue = function() return false end
  table.wipe = table.wipe or env.wipe -- luacheck: ignore 142 143

  -- Frames / UI
  env.CreateFrame = function(_, name) return World.NewFrame(c, name) end
  env.UIParent = World.NewFrame(c, "UIParent")
  env.Minimap = World.NewFrame(c, "Minimap")
  env.GameTooltip = World.NewFrame(c, "GameTooltip")
  env.WorldFrame = World.NewFrame(c, "WorldFrame")
  env.UISpecialFrames = {}
  env.NUM_CHAT_WINDOWS = 0
  env.DEFAULT_CHAT_FRAME = { AddMessage = function(_, msg) c.chat[#c.chat + 1] = msg end }
  env.ChatFrame_AddMessageEventFilter = function() end
  env.EventRegistry = { RegisterCallback = function() end }
  env.PlaySound = function() end
  env.FlashClientIcon = function() c.flashed = (c.flashed or 0) + 1 end
  env.SOUNDKIT = { TELL_MESSAGE = 1, READY_CHECK = 2 }
  env.RAID_CLASS_COLORS = {}
  env.ERR_CHAT_PLAYER_NOT_FOUND_S = "No player named '%s' is currently playing."
  env.GetFramerate = function() return 60 end
  env.InCombatLockdown = function() return false end
  env.IsShiftKeyDown = function() return false end
  env.GetCursorPosition = function() return 0, 0 end
  env.GetTime = function() return world.now end
  env.Settings = {
    RegisterCanvasLayoutCategory = function() return { GetID = function() return 1 end, ID = 1 } end,
    RegisterCanvasLayoutSubcategory = function() return { GetID = function() return 2 end, ID = 2 } end,
    RegisterAddOnCategory = function() end,
  }
  env.C_Timer = {
    After = function(d, fn) world:After(c, d, fn) end,
    NewTimer = function(d, fn)
      local t = { cancelled = false }
      world:After(c, d, function() if not t.cancelled then fn(t) end end)
      t.Cancel = function(timer) timer.cancelled = true end
      return t
    end,
  }

  -- Player / time
  env.UnitName = function(u) if u == "player" then return c.name, c.surname end end
  env.UnitNameUnmodified = env.UnitName
  env.SlashCmdList = {}
  env.hash_SlashCmdList = {}
  env.Ambiguate = function(name) return name end
  env.IsLoggedIn = function() return c.loggedIn == true end
  env.GameFontNormal, env.GameFontHighlight = {}, {}
  env.GameFontNormalSmall, env.GameFontHighlightSmall, env.GameFontNormalLarge = {}, {}, {}
  env.UnitClass = function() return c.class, c.class, 1 end
  env.UnitRace = function() return "Human", "Human", 1 end
  env.UnitLevel = function() return c.level end
  env.UnitFactionGroup = function() return "Alliance", "Alliance" end
  env.GetLocale = function() return "enUS" end
  env.GetCurrentRegion = function() return 3 end
  env.GetCurrentRegionName = function() return "EU" end
  env.GetRealmName = function() return world.realmless and "" or REALM end
  env.GetNormalizedRealmName = function() return world.realmless and "" or REALM_NORM end
  env.GetServerTime = serverTime
  env.C_DateAndTime = {
    GetCurrentCalendarTime = function()
      local t = os.date("!*t", serverTime() + REALM_OFFSET)
      return { year = t.year, month = t.month, monthDay = t.day, hour = t.hour, minute = t.min, weekday = t.wday }
    end,
  }

  -- Guild
  local function roster()
    local list = {}
    local g = c.guild and world.guilds[c.guild]
    if g then
      for full, m in pairs(g.members) do
        list[#list + 1] = { full = full, rank = m.rank, class = m.class, level = m.level }
      end
      table.sort(list, function(a, b) return a.full < b.full end)
    end
    return list
  end
  env.IsInGuild = function() return c.guild ~= nil end
  env.GetGuildInfo = function() if c.guild then return c.guild, "Rank" .. c.rank, c.rank, nil end end
  env.GetNumGuildMembers = function() return #roster() end
  env.GetGuildRosterInfo = function(i)
    local m = roster()[i]
    if m then return m.full, "Rank" .. m.rank, m.rank, m.level or 60, m.class, "", "", "", world:FindOnline(m.full) ~= nil, 0, m.class end
  end
  env.GuildControlGetNumRanks = function() return 6 end
  env.GuildControlGetRankName = function(i) return "Rank" .. (i - 1) end
  env.C_GuildInfo = {
    GuildRoster = function()
      if c.guild then world:After(c, 0.2, function() world:Fire(c, "GUILD_ROSTER_UPDATE") end) end
    end,
  }

  -- Chat / channels
  env.Enum = { SendAddonMessageResult = RESULT }
  env.C_ChatInfo = {
    RegisterAddonMessagePrefix = function() return true end,
    IsAddonMessagePrefixRegistered = function() return true end,
    SendAddonMessage = function(prefix, text, chatType, target) return world:Send(c, prefix, text, chatType, target) end,
    InChatMessagingLockdown = function() return c.lockdown end,
  }
  env.C_ChatInfo.SendAddonMessageLogged = env.C_ChatInfo.SendAddonMessage
  env.JoinTemporaryChannel = function(name)
    if not c.chanIds[name] then
      c.chanIds[name] = c.nextChan
      c.nextChan = c.nextChan + 1
    end
    world.channels[name] = world.channels[name] or {}
    world.channels[name][c] = true
  end
  env.LeaveChannelByName = function(name)
    c.chanIds[name] = nil
    if world.channels[name] then world.channels[name][c] = nil end
  end
  env.GetChannelName = function(name)
    local id = c.chanIds[name]
    if id then return id, name end
    return 0, nil
  end
  env.GetChannelList = function()
    local out = {}
    for name, id in pairs(c.chanIds) do
      out[#out + 1] = id; out[#out + 1] = name; out[#out + 1] = false
    end
    return unpack(out)
  end

  -- Group
  env.IsInGroup = function() return false end
  env.IsInRaid = function() return false end
  env.GetNumGroupMembers = function() return 0 end
  env.UnitIsGroupLeader = function() return true end
  env.UnitIsGroupAssistant = function() return false end
  env.UnitInParty = function() return false end
  env.UnitInRaid = function() return nil end
  env.C_PartyInfo = {
    InviteUnit = function(name) c.invited = c.invited or {}; table.insert(c.invited, name) end,
    ConvertToRaid = function() end,
  }
end

return World
