-- Main window: month grid + list of the selected day's events.
local _, ns = ...
local MC, U, L, UI = ns.MC, ns.Util, ns.L, ns.UI
local Main = {}
UI.Main = Main

local CELL_W, CELL_H = 88, 68
local LINES_PER_CELL = 3
local DAY_ROWS = 12

local frame
local state = { year = nil, month = nil, selected = nil, group = nil }

local function catColor(cat) return ns.Notify.CAT_COLORS[cat] or "ffffffff" end

local function createWindow()
  local ok, f = pcall(CreateFrame, "Frame", "MirabellasCalendarFrame", UIParent, "BasicFrameTemplateWithInset")
  if not ok then
    f = CreateFrame("Frame", "MirabellasCalendarFrame", UIParent, "BackdropTemplate")
    f:SetBackdrop({
      bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
      edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
      tile = true, tileSize = 32, edgeSize = 32,
      insets = { left = 11, right = 12, top = 12, bottom = 11 },
    })
    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -4, -4)
  end
  f:SetSize(900, 560)
  f:SetPoint("CENTER")
  f:SetFrameStrata("HIGH")
  f:SetMovable(true)
  f:EnableMouse(true)
  f:SetClampedToScreen(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", f.StopMovingOrSizing)
  tinsert(UISpecialFrames, "MirabellasCalendarFrame")

  local title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  title:SetPoint("TOP", 0, -6)
  title:SetText(MC.TITLE)
  f.titleText = title
  return f
end

local function button(parent, text, width, onClick)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(width, 22)
  b:SetText(text)
  b:SetScript("OnClick", onClick)
  return b
end

local function groupFilterText()
  if not state.group then return L["All groups"] end
  local g = ns.Groups:Get(state.group)
  return g and g.name or L["All groups"]
end

local function openGroupMenu(owner)
  local groups = ns.Groups:MyGroups()
  if MenuUtil and MenuUtil.CreateContextMenu then
    MenuUtil.CreateContextMenu(owner, function(_, root)
      root:CreateButton(L["All groups"], function() state.group = nil; Main:Refresh() end)
      for _, g in ipairs(groups) do
        root:CreateButton(g.name, function() state.group = g.id; Main:Refresh() end)
      end
    end)
  else
    -- Fallback: cycle through groups
    local ids = { false }
    for _, g in ipairs(groups) do ids[#ids + 1] = g.id end
    local idx = 1
    for i, id in ipairs(ids) do if id == (state.group or false) then idx = i end end
    state.group = ids[idx % #ids + 1] or nil
    Main:Refresh()
  end
end

local function build()
  local f = createWindow()

  -- Top bar
  local prev = button(f, "<", 26, function() Main:ShiftMonth(-1) end)
  prev:SetPoint("TOPLEFT", 16, -32)
  f.monthText = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  f.monthText:SetPoint("LEFT", prev, "RIGHT", 8, 0)
  f.monthText:SetWidth(170)
  local nextB = button(f, ">", 26, function() Main:ShiftMonth(1) end)
  nextB:SetPoint("LEFT", f.monthText, "RIGHT", 8, 0)
  local todayB = button(f, L["Today"], 70, function() Main:GoToday() end)
  todayB:SetPoint("LEFT", nextB, "RIGHT", 6, 0)

  f.groupBtn = button(f, "", 170, function(self) openGroupMenu(self) end)
  f.groupBtn:SetPoint("LEFT", todayB, "RIGHT", 16, 0)

  local optB = button(f, L["Options"], 80, function() ns.Options:Open() end)
  optB:SetPoint("TOPRIGHT", -16, -32)
  local grpB = button(f, L["Groups"], 80, function() UI.Groups:Open() end)
  grpB:SetPoint("RIGHT", optB, "LEFT", -4, 0)
  local newB = button(f, L["New event"], 100, function() UI.Editor:Open(nil, state.selected) end)
  newB:SetPoint("RIGHT", grpB, "LEFT", -4, 0)
  -- Translated labels are re-applied in Refresh, so a language change shows at once.
  f.labels = { [todayB] = "Today", [optB] = "Options", [grpB] = "Groups", [newB] = "New event" }

  -- Weekday header
  f.weekHeaders = {}
  for i = 1, 7 do
    local h = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    h:SetPoint("TOPLEFT", 16 + (i - 1) * CELL_W, -64)
    h:SetWidth(CELL_W)
    f.weekHeaders[i] = h
  end

  -- Day cells
  f.cells = {}
  for row = 0, 5 do
    for col = 0, 6 do
      local c = CreateFrame("Button", nil, f, "BackdropTemplate")
      c:SetSize(CELL_W - 2, CELL_H - 2)
      c:SetPoint("TOPLEFT", 16 + col * CELL_W, -80 - row * CELL_H)
      c:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
      c:RegisterForClicks("LeftButtonUp", "RightButtonUp")
      c.num = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      c.num:SetPoint("TOPLEFT", 4, -3)
      c.lines = {}
      for i = 1, LINES_PER_CELL + 1 do
        local fs = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        fs:SetPoint("TOPLEFT", 4, -4 - i * 12)
        fs:SetWidth(CELL_W - 10)
        fs:SetJustifyH("LEFT")
        fs:SetWordWrap(false)
        c.lines[i] = fs
      end
      c:SetScript("OnClick", function(self, btn)
        state.selected = self.day
        if btn == "RightButton" then UI.Editor:Open(nil, self.day) end
        Main:Refresh()
      end)
      c:SetScript("OnEnter", function(self)
        if not self.occ or #self.occ == 0 then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(U.FormatDate(self.day))
        for _, o in ipairs(self.occ) do
          GameTooltip:AddDoubleLine("|c" .. catColor(o.ev.cat) .. o.ev.title .. "|r", MC:FormatOcc(o.ev, o.day, false), 1, 1, 1, 1, 1, 1)
        end
        GameTooltip:AddLine(L["Right-click: new event on this day"], 0.6, 0.8, 1)
        GameTooltip:Show()
      end)
      c:SetScript("OnLeave", function() GameTooltip:Hide() end)
      f.cells[#f.cells + 1] = c
    end
  end

  -- Day panel
  local px = 16 + 7 * CELL_W + 12
  f.dayTitle = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  f.dayTitle:SetPoint("TOPLEFT", px, -64)
  f.dayTitle:SetWidth(240)
  f.dayTitle:SetJustifyH("LEFT")
  f.rows = {}
  for i = 1, DAY_ROWS do
    local r = CreateFrame("Button", nil, f, "BackdropTemplate")
    r:SetSize(244, 34)
    r:SetPoint("TOPLEFT", px, -84 - (i - 1) * 36)
    r:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8" })
    r:SetBackdropColor(1, 1, 1, 0.05)
    r:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    r.top = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    r.top:SetPoint("TOPLEFT", 6, -4)
    r.top:SetWidth(232)
    r.top:SetJustifyH("LEFT")
    r.top:SetWordWrap(false)
    r.sub = r:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    r.sub:SetPoint("TOPLEFT", 6, -19)
    r.sub:SetWidth(232)
    r.sub:SetJustifyH("LEFT")
    r.sub:SetWordWrap(false)
    r:SetScript("OnClick", function(self) if self.o then UI.Detail:Open(self.o.ev.id, self.o.day) end end)
    f.rows[i] = r
  end
  f.empty = f:CreateFontString(nil, "OVERLAY", "GameFontDisable")
  f.empty:SetPoint("TOPLEFT", px, -90)
  f.empty:SetText(L["No events on this day"])

  f.unanswered = button(f, "", 244, function()
    local _, list = ns.Store:Unanswered(14)
    if list[1] then UI.Detail:Open(list[1].ev.id, list[1].day) end
  end)
  f.unanswered:SetPoint("BOTTOMLEFT", px, 16)

  f.hint = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  f.hint:SetPoint("BOTTOMLEFT", 16, 14)

  f:SetScript("OnShow", function() Main:Refresh() end)
  f:Hide() -- frames are created visible; Toggle/Show decide
  return f
end

local function statusText(o)
  local who, e = ns.Store:MyEntry(o.key)
  if not e then return "|cffff5555" .. L["no answer"] .. "|r" end
  local res = ns.Signups.Compute(ns.Store:Entries(o.key), o.ev.caps, o.ev.size)
  local st = ns.Signups.PlayerState(res, who)
  local as = who ~= MC:Me() and (" " .. UI.ClassName(who, e.c)) or ""
  if st == "confirmed" then return "|cff55ff55" .. L["signed up"] .. "|r " .. UI.RoleIcon(e.r) .. as end
  if st == "bench" then return "|cffffcc00" .. L["bench"] .. "|r " .. UI.RoleIcon(e.r) .. as end
  if st == "maybe" then return "|cffffcc00" .. L["maybe"] .. "|r" .. as end
  return "|cff999999" .. L["declined"] .. "|r"
end

local function ensureState()
  local today = MC:Today()
  if not state.year then
    local y, m = U.YMDFromDay(today)
    state.year, state.month = y, m
  end
  state.selected = state.selected or today
  return today
end

function Main:Refresh()
  if not frame or not frame:IsShown() then return end
  local today = ensureState()
  if state.group and not ns.Groups:AmMember(state.group) then state.group = nil end

  for b, key in pairs(frame.labels) do UI.FitButton(b, L[key], 60) end
  for i, h in ipairs(frame.weekHeaders) do h:SetText(L[MC.WEEKDAYS[i]]) end
  frame.empty:SetText(L["No events on this day"])
  frame.monthText:SetText(L[MC.MONTHS[state.month]] .. " " .. state.year)
  UI.FitButton(frame.groupBtn, L["Group:"] .. " " .. groupFilterText(), 120, 220)

  local first = U.DayFromYMD(state.year, state.month, 1)
  local gridStart = first - (U.Weekday(first) - 1)
  local gridEnd = gridStart + 41
  local occ = ns.Store:Occurrences(gridStart, gridEnd, state.group)
  local byDay = {}
  for _, o in ipairs(occ) do
    byDay[o.day] = byDay[o.day] or {}
    table.insert(byDay[o.day], o)
  end

  for i, c in ipairs(frame.cells) do
    local day = gridStart + i - 1
    local _, m, d = U.YMDFromDay(day)
    c.day = day
    c.occ = byDay[day]
    c.num:SetText(d)
    local inMonth = m == state.month
    c.num:SetTextColor(inMonth and 1 or 0.45, inMonth and 1 or 0.45, inMonth and 1 or 0.45)
    if day == state.selected then
      c:SetBackdropColor(0.25, 0.45, 0.7, 0.45)
    elseif day == today then
      c:SetBackdropColor(0.35, 0.3, 0.1, 0.45)
    else
      c:SetBackdropColor(0, 0, 0, inMonth and 0.45 or 0.25)
    end
    c:SetBackdropBorderColor(day == today and 1 or 0.3, day == today and 0.82 or 0.3, day == today and 0 or 0.3, 1)
    local list = byDay[day] or {}
    for li = 1, LINES_PER_CELL + 1 do
      local fs = c.lines[li]
      local o = list[li]
      if li <= LINES_PER_CELL and o then
        fs:SetText("|c" .. catColor(o.ev.cat) .. U.FormatTime(o.ev.startMin) .. " " .. o.ev.title .. "|r")
      elseif li == LINES_PER_CELL + 1 and #list > LINES_PER_CELL then
        fs:SetText(string.format(L["+%d more"], #list - LINES_PER_CELL))
      else
        fs:SetText("")
      end
    end
  end

  -- Day panel
  local sel = state.selected
  frame.dayTitle:SetText(L[MC.WEEKDAYS[U.Weekday(sel)]] .. " " .. U.FormatDate(sel))
  local dayList = ns.Store:Occurrences(sel, sel, state.group)
  for i, r in ipairs(frame.rows) do
    local o = dayList[i]
    r.o = o
    if o then
      local g = ns.Groups:Get(o.ev.g)
      r.top:SetText(MC:FormatOcc(o.ev, o.day, false) .. "  |c" .. catColor(o.ev.cat) .. o.ev.title .. "|r")
      r.sub:SetText((g and g.name or "?") .. "  -  " .. statusText(o))
      r:Show()
    else
      r:Hide()
    end
  end
  frame.empty:SetShown(#dayList == 0)

  local n = ns.Store:Unanswered(14)
  frame.unanswered:SetText(n > 0 and string.format(L["%d events waiting for your answer"], n) or L["All caught up"])
  frame.unanswered:SetEnabled(n > 0)

  local mode = MC.db.profile.timeMode == "local" and L["local time"] or L["realm time"]
  frame.hint:SetText(string.format(L["Times shown in %s. Grid uses realm time."], mode))
end

function Main:ShiftMonth(delta)
  ensureState()
  state.year, state.month = U.AddMonths(state.year, state.month, delta)
  self:Refresh()
end

function Main:GoToday()
  local today = MC:Today()
  state.year, state.month = U.YMDFromDay(today)
  state.selected = today
  self:Refresh()
end

function Main:Toggle()
  frame = frame or build()
  if frame:IsShown() then
    frame:Hide()
  else
    UI.Opaque(frame, 3)
    frame:Show()
    self:Refresh()
    ns.Notify:MarkAllViewed()
  end
end

function Main:Show()
  frame = frame or build()
  UI.Opaque(frame, 3)
  frame:Show()
  self:Refresh()
  ns.Notify:MarkAllViewed()
end
