-- In-game notifications: chat line with a clickable link, popup with quick
-- sign-up buttons, minimap button with a counter, sound. Each one can be
-- switched off in the options.
local ADDON, ns = ...
local MC, U, L, R, M = ns.MC, ns.Util, ns.L, ns.Recurrence, ns.Model
local Notify = {}
ns.Notify = Notify

local LINK_PREFIX = "addon:" .. ADDON .. ":"

local function opt(k) return MC.db.profile.notify[k] end

------------------------------------------------------------------------
-- Shared formatting
------------------------------------------------------------------------
Notify.CAT_COLORS = {
  raid = "ffff8000", dungeon = "ff4fa3ff", bg = "ffff4040", pvp = "ffc070ff", other = "ffcccccc",
}
Notify.CAT_LABELS = { raid = "Raid", dungeon = "Dungeon", bg = "Battleground", pvp = "PvP", other = "Other" }

function Notify:CatText(cat)
  return "|c" .. (self.CAT_COLORS[cat] or "ffffffff") .. L[self.CAT_LABELS[cat] or "Other"] .. "|r"
end

function Notify:Link(ev, day, text)
  return string.format("|H%sopen:%s:%d|h|c%s[%s]|r|h", LINK_PREFIX, ev.id, day, MC.COLOR, text or L["Open"])
end

function Notify:Sound()
  if opt("sound") then PlaySound(SOUNDKIT.TELL_MESSAGE or 3081, "Master") end
end

------------------------------------------------------------------------
-- New events (batched: a sync after login can bring many at once)
------------------------------------------------------------------------
local batch = {}

function Notify:NewEvent(ev)
  if MC.db.char.seen[ev.id] then return end
  batch[#batch + 1] = ev.id
  if not self.batchTimer then
    self.batchTimer = MC:ScheduleTimer(function() self:FlushNew() end, 3)
  end
end

function Notify:FlushNew()
  self.batchTimer = nil
  local today = MC:Today()
  local list = {}
  for _, id in ipairs(batch) do
    local ev = ns.Store:Get(id)
    if ev and not MC.db.char.seen[id] then
      local day = R.NextOccurrence(ev, today, 60)
      if day then list[#list + 1] = { ev = ev, day = day, key = M.OccKey(id, day) } end
      MC.db.char.seen[id] = true
    end
  end
  wipe(batch)
  if #list == 0 then return end

  if opt("chat") then
    if #list > 3 then
      MC:Print(L["%d new events in your calendar. Type /mcal to see them."], #list)
    else
      for _, o in ipairs(list) do
        MC:Print(L["New %s: %s - %s by %s %s"], self:CatText(o.ev.cat), o.ev.title,
          MC:FormatOcc(o.ev, o.day), U.ShortName(o.ev.creator), self:Link(o.ev, o.day))
      end
    end
  end
  if opt("popup") then
    for _, o in ipairs(list) do self:QueuePopup({ kind = "new", o = o }) end
  end
  self:Sound()
  self:FlashTaskbar()
  self:UpdateCounter()
end

-- Events another character on this account already received: notify once.
function Notify:CheckUnseen()
  local _, list = ns.Store:Unanswered(14)
  for _, o in ipairs(list) do
    if not MC.db.char.seen[o.ev.id] and o.ev.creator ~= MC:Me() then self:NewEvent(o.ev) end
  end
end

function Notify:JoinRequest(gid, name)
  local g = ns.Groups:Get(gid)
  if opt("chat") then
    MC:Print(L["%s asks to join %s. %s"], U.ShortName(name), g and g.name or "?",
      string.format("|H%sgroups|h|c%s[%s]|r|h", LINK_PREFIX, MC.COLOR, L["Review"]))
  end
  self:Sound()
end

-- as: the alt I signed up with, if not the character I'm playing
function Notify:Reminder(o, minutes, as)
  local msg = string.format(L["%s starts in %d min (%s)."], o.ev.title, minutes, MC:FormatOcc(o.ev, o.day, false))
  if as then msg = msg .. " " .. string.format(L["You signed up as %s - log in on that character."], U.ShortName(as)) end
  MC:Print("%s %s", msg, self:Link(o.ev, o.day))
  if opt("popup") then self:QueuePopup({ kind = "reminder", o = o, text = msg }) end
  if opt("sound") then PlaySound(SOUNDKIT.READY_CHECK or 8960, "Master") end
  if RaidNotice_AddMessage and RaidWarningFrame then
    RaidNotice_AddMessage(RaidWarningFrame, msg, ChatTypeInfo and ChatTypeInfo.RAID_WARNING or { r = 1, g = 0.5, b = 0 })
  end
end

------------------------------------------------------------------------
-- Chat links
------------------------------------------------------------------------
function Notify:HandleLink(link)
  if type(link) ~= "string" or link:sub(1, #LINK_PREFIX) ~= LINK_PREFIX then return end
  local rest = link:sub(#LINK_PREFIX + 1)
  if rest == "groups" then
    ns.UI.Groups:Open()
    return
  end
  local id, day = rest:match("^open:(.+):(%d+)$")
  if id then ns.UI.Detail:Open(id, tonumber(day)) end
end

local function hookLinks()
  if EventRegistry and EventRegistry.RegisterCallback then
    EventRegistry:RegisterCallback("SetItemRef", function(...)
      for i = 1, select("#", ...) do
        local v = select(i, ...)
        if type(v) == "string" and v:sub(1, 6) == "addon:" then
          Notify:HandleLink(v)
          return
        end
      end
    end, Notify)
  else
    hooksecurefunc("SetItemRef", function(link) Notify:HandleLink(link) end)
  end
end

------------------------------------------------------------------------
-- Popup (one at a time, never during combat)
------------------------------------------------------------------------
local popupQueue = {}
local popup

local function buildPopup()
  local f = CreateFrame("Frame", "MirabellasCalendarPopup", UIParent, "BackdropTemplate")
  f:SetSize(360, 150)
  f:SetPoint("TOP", 0, -140)
  f:SetFrameStrata("DIALOG")
  f:SetBackdrop({
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true, tileSize = 32, edgeSize = 32,
    insets = { left = 11, right = 12, top = 12, bottom = 11 },
  })
  f:EnableMouse(true)
  f:SetMovable(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", f.StopMovingOrSizing)

  f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  f.title:SetPoint("TOP", 0, -18)
  f.title:SetText(MC.TITLE)
  f.text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  f.text:SetPoint("TOPLEFT", 20, -42)
  f.text:SetPoint("TOPRIGHT", -20, -42)
  f.text:SetJustifyH("CENTER")

  local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", -4, -4)
  close:SetScript("OnClick", function() Notify:NextPopup(true) end)

  f.buttons = {}
  local function button(key, label, x, width)
    local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    b:SetSize(width or 64, 22)
    b:SetPoint("BOTTOMLEFT", x, 16)
    b:SetText(label)
    f.buttons[key] = b
    return b
  end
  local x = 18
  for _, role in ipairs({ "tank", "heal", "dps" }) do
    local b = button(role, ns.UI.RoleIcon(role) .. " " .. L[ns.UI.ROLE_LABELS[role]], x, 74)
    b:SetScript("OnClick", function()
      local o = f.current and f.current.o
      if o then
        MC.db.char.lastRole = role
        ns.Store:SetSignup(o.key, "yes", role)
      end
      Notify:NextPopup(true)
    end)
    x = x + 76
  end
  local maybe = button("maybe", L["Maybe"], x, 50)
  maybe:SetScript("OnClick", function()
    local o = f.current and f.current.o
    if o then ns.Store:SetSignup(o.key, "maybe", MC.db.char.lastRole or "dps") end
    Notify:NextPopup(true)
  end)
  local no = button("no", L["No"], x + 52, 40)
  no:SetScript("OnClick", function()
    local o = f.current and f.current.o
    if o then ns.Store:SetSignup(o.key, "no", MC.db.char.lastRole or "dps") end
    Notify:NextPopup(true)
  end)
  local details = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
  details:SetSize(90, 20)
  details:SetPoint("BOTTOM", 0, 42)
  details:SetText(L["Details"])
  details:SetScript("OnClick", function()
    local o = f.current and f.current.o
    if o then ns.UI.Detail:Open(o.ev.id, o.day) end
    Notify:NextPopup(true)
  end)
  f.details = details
  f:Hide()
  return f
end

function Notify:QueuePopup(item)
  popupQueue[#popupQueue + 1] = item
  if not (popup and popup:IsShown()) then self:NextPopup(false) end
end

function Notify:NextPopup(dismissCurrent)
  if dismissCurrent and popup and popup.current then
    local o = popup.current.o
    if o and popup.current.kind == "new" then MC.db.char.answered[o.key] = true end
    popup.current = nil
    popup:Hide()
    self:UpdateCounter()
  end
  if InCombatLockdown() then return end -- resumed on PLAYER_REGEN_ENABLED
  local item = table.remove(popupQueue, 1)
  while item and not ns.Store:Get(item.o.ev.id) do item = table.remove(popupQueue, 1) end
  if not item then return end
  popup = popup or buildPopup()
  popup.current = item
  local o = item.o
  local text = item.text or string.format("%s\n|cffffffff%s|r\n%s  -  %s",
    self:CatText(o.ev.cat), o.ev.title, MC:FormatOcc(o.ev, o.day), U.ShortName(o.ev.creator))
  popup.text:SetText(text)
  local showSignup = item.kind == "new"
  for _, b in pairs(popup.buttons) do b:SetShown(showSignup) end
  -- Labels follow the current language setting
  for role, label in pairs(ns.UI.ROLE_LABELS) do
    popup.buttons[role]:SetText(ns.UI.RoleIcon(role) .. " " .. L[label])
  end
  popup.buttons.maybe:SetText(L["Maybe"])
  popup.buttons.no:SetText(L["No"])
  popup.details:SetText(L["Details"])
  ns.UI.Opaque(popup, 10)
  popup:Show()
end

------------------------------------------------------------------------
-- Minimap button
------------------------------------------------------------------------
local mm

local function placeMinimap()
  local angle = math.rad(MC.db.profile.minimap.angle or 215)
  local r = (Minimap:GetWidth() / 2) + 8
  mm:ClearAllPoints()
  mm:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * r, math.sin(angle) * r)
end

local function buildMinimap()
  local b = CreateFrame("Button", "MirabellasCalendarMinimapButton", Minimap)
  b:SetSize(31, 31)
  b:SetFrameStrata("MEDIUM")
  b:SetFrameLevel(8)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:RegisterForDrag("LeftButton")
  b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

  local bg = b:CreateTexture(nil, "BACKGROUND")
  bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
  bg:SetSize(20, 20)
  bg:SetPoint("TOPLEFT", 7, -5)
  local icon = b:CreateTexture(nil, "ARTWORK")
  icon:SetTexture("Interface\\Icons\\INV_Misc_Note_06")
  icon:SetSize(17, 17)
  icon:SetPoint("TOPLEFT", 7, -6)
  icon:SetTexCoord(0.05, 0.95, 0.05, 0.95)
  local border = b:CreateTexture(nil, "OVERLAY")
  border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  border:SetSize(53, 53)
  border:SetPoint("TOPLEFT")

  local badge = b:CreateTexture(nil, "OVERLAY", nil, 2)
  badge:SetColorTexture(0.85, 0.1, 0.1, 1)
  badge:SetSize(14, 14)
  badge:SetPoint("TOPRIGHT", 2, 2)
  local count = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  count:SetPoint("CENTER", badge, "CENTER", 0, 0)
  b.badge, b.count = badge, count

  -- Golden glow that pulses while there are new events
  local glow = b:CreateTexture(nil, "OVERLAY", nil, 1)
  glow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
  glow:SetBlendMode("ADD")
  glow:SetVertexColor(1, 0.82, 0.2)
  glow:SetSize(58, 58)
  glow:SetPoint("CENTER", icon, "CENTER", 0, 0)
  glow:SetAlpha(0)
  local pulse = glow:CreateAnimationGroup()
  pulse:SetLooping("BOUNCE")
  local fade = pulse:CreateAnimation("Alpha")
  fade:SetFromAlpha(0.1)
  fade:SetToAlpha(1)
  fade:SetDuration(0.8)
  fade:SetSmoothing("IN_OUT")
  pulse:SetScript("OnStop", function() glow:SetAlpha(0) end)
  b.glow, b.pulse = glow, pulse

  b:SetScript("OnClick", function(_, button)
    if button == "RightButton" then
      ns.Options:Open()
    elseif IsShiftKeyDown() then
      ns.UI.Groups:Open()
    else
      ns.UI.Main:Toggle()
    end
  end)
  b:SetScript("OnDragStart", function(self)
    self:SetScript("OnUpdate", function()
      local mx, my = Minimap:GetCenter()
      local px, py = GetCursorPosition()
      local scale = Minimap:GetEffectiveScale()
      px, py = px / scale, py / scale
      MC.db.profile.minimap.angle = math.deg(math.atan2(py - my, px - mx)) % 360
      placeMinimap()
    end)
  end)
  b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
  b:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine(MC.TITLE)
    local fresh = Notify:NewCount()
    if fresh > 0 then GameTooltip:AddLine(string.format(L["%d new events - open the calendar"], fresh), 1, 0.82, 0.2) end
    local n = ns.Store:Unanswered(14)
    if n > 0 then GameTooltip:AddLine(string.format(L["%d events waiting for your answer"], n), 1, 0.3, 0.3) end
    local today = MC:Today()
    local shown = 0
    for _, o in ipairs(ns.Store:Occurrences(today, today + 14)) do
      if MC:OccStart(o.ev, o.day) > MC:Now() then
        GameTooltip:AddDoubleLine("|c" .. (Notify.CAT_COLORS[o.ev.cat] or "ffffffff") .. o.ev.title .. "|r",
          MC:FormatOcc(o.ev, o.day), 1, 1, 1, 0.8, 0.8, 0.8)
        shown = shown + 1
        if shown >= 5 then break end
      end
    end
    if shown == 0 then GameTooltip:AddLine(L["No upcoming events"], 0.7, 0.7, 0.7) end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(L["Click: calendar  |  Shift-click: groups  |  Right-click: options"], 0.6, 0.8, 1)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  return b
end

function Notify:UpdateMinimap()
  if not opt("minimap") then
    if mm then mm:Hide() end
    return
  end
  mm = mm or buildMinimap()
  placeMinimap()
  mm:Show()
  self:UpdateCounter()
end

function Notify:UpdateCounter()
  if not mm or not mm:IsShown() then return end
  local n = ns.Store:Unanswered(14)
  mm.badge:SetShown(n > 0)
  mm.count:SetShown(n > 0)
  mm.count:SetText(n > 9 and "9+" or tostring(n))
  local pulsing = opt("pulse") and self:NewCount() > 0
  if pulsing and not mm.pulse:IsPlaying() then
    mm.pulse:Play()
  elseif not pulsing and mm.pulse:IsPlaying() then
    mm.pulse:Stop()
  end
end

------------------------------------------------------------------------
-- "New" = upcoming events by someone else that I haven't looked at yet
-- (opening the calendar, the event's details or signing up counts).
------------------------------------------------------------------------
function Notify:NewCount()
  local viewed = MC.db.char.viewed
  local me = MC:Me()
  local today = MC:Today()
  local ids = {}
  local n = 0
  for _, o in ipairs(ns.Store:Occurrences(today, today + 60)) do
    local id = o.ev.id
    if not ids[id] and not viewed[id] and o.ev.creator ~= me then
      ids[id] = true
      n = n + 1
    end
  end
  return n
end

function Notify:MarkViewed(id)
  if id and not MC.db.char.viewed[id] then
    MC.db.char.viewed[id] = true
    self:UpdateCounter()
  end
end

function Notify:MarkAllViewed()
  local today = MC:Today()
  for _, o in ipairs(ns.Store:Occurrences(today - 7, today + 60)) do
    MC.db.char.viewed[o.ev.id] = true
  end
  self:UpdateCounter()
end

-- Blink the game's taskbar / Dock icon when the game is in the background
function Notify:FlashTaskbar()
  if opt("flash") and FlashClientIcon then FlashClientIcon() end
end

function Notify:Init()
  -- First run of this version: everything already notified counts as viewed.
  local c = MC.db.char
  if not c.viewedInit then
    for id in pairs(c.seen) do c.viewed[id] = true end
    c.viewedInit = true
  end
  hookLinks()
  self:UpdateMinimap()
  local pending
  MC:On("MC_DATA_CHANGED", function()
    if pending then return end
    pending = MC:ScheduleTimer(function()
      pending = nil
      self:UpdateCounter()
    end, 1)
  end)
  MC:On("PLAYER_REGEN_ENABLED", function()
    if not (popup and popup:IsShown()) and #popupQueue > 0 then self:NextPopup(false) end
  end)
  MC:ScheduleTimer(function() self:CheckUnseen() end, 20)
end
