-- Create / edit event form.
local _, ns = ...
local MC, U, L, UI, A, R = ns.MC, ns.Util, ns.L, ns.UI, ns.Activities, ns.Recurrence
local AceGUI = LibStub("AceGUI-3.0")
local Editor = {}
UI.Editor = Editor

local window

local function categoryList()
  local list, order = {}, {}
  for _, c in ipairs(ns.Model.CATEGORIES) do
    list[c] = L[ns.Notify.CAT_LABELS[c]]
    order[#order + 1] = c
  end
  return list, order
end

-- Fills the activity dropdown; dungeons get "Endgame" / "Leveling" header rows.
local function fillActivities(dropdown, cat)
  local tr = function(n) return L[n] end
  dropdown:SetList({}, {})
  for i, sec in ipairs(A.Sections(cat)) do
    if sec.title and #sec.items > 0 then
      dropdown:AddItem("_header" .. i, "|cffffd100" .. L[sec.title] .. "|r", "Dropdown-Item-Header")
    end
    for _, a in ipairs(sec.items) do dropdown:AddItem(a.id, A.Label(a, tr)) end
  end
  dropdown:AddItem("custom", L["Custom"])
end

local function groupList()
  local list, order = {}, {}
  for _, g in ipairs(ns.Groups:MyGroups()) do
    list[g.id] = g.name .. (g.kind == "guild" and (" (" .. L["guild"] .. ")") or "")
    order[#order + 1] = g.id
  end
  return list, order
end

-- Model for the form; filled from an existing event or defaults
local function initialValues(ev, day)
  if ev then
    local v = U.CopyTable(ev)
    v.rec = v.rec or { type = "none" }
    return v
  end
  local groups = ns.Groups:MyGroups()
  return {
    g = groups[1] and groups[1].id,
    title = "", cat = "raid", act = nil,
    size = 10, caps = { tank = 2, heal = 2, dps = 6 },
    startDay = day or MC:Today(), startMin = 20 * 60, dur = 180,
    rec = { type = "none", interval = 1, days = {}, monthMode = "day", endType = "never" },
    desc = "",
  }
end

function Editor:Open(eventId, day)
  local ev = eventId and ns.Store:Get(eventId)
  if eventId and not ev then return end
  if ev and not ns.Groups:CanEditEvent(ev) then
    MC:Print(L["Only the creator or an officer can edit this event."])
    return
  end
  if #ns.Groups:MyGroups() == 0 then
    MC:Print(L["You are not in a guild or group yet. Create or join a group first (/mcal groups)."])
    UI.Groups:Open()
    return
  end
  if window then window:Release() end
  local v = initialValues(ev, day)
  v.rec.days = v.rec.days or {}

  local f = AceGUI:Create("Frame")
  window = f
  f:SetTitle(ev and L["Edit event"] or L["New event"])
  f:SetStatusText(L["Times are in realm (server) time."])
  f:SetLayout("Fill")
  f:SetWidth(560)
  f:SetHeight(640)
  f:SetCallback("OnClose", function(w) AceGUI:Release(w); window = nil end)
  UI.Opaque(f.frame)

  local scroll = AceGUI:Create("ScrollFrame")
  scroll:SetLayout("Flow")
  f:AddChild(scroll)

  local widgets = {}
  local function add(w, width)
    if width == "full" then w:SetFullWidth(true) elseif width then w:SetRelativeWidth(width) end
    scroll:AddChild(w)
    return w
  end

  -- Title
  local title = add(AceGUI:Create("EditBox"), "full")
  title:SetLabel(L["Title"])
  title:SetMaxLetters(64)
  title:SetText(v.title or "")
  title:DisableButton(true)
  title:SetCallback("OnTextChanged", function(_, _, t) v.title = t end)

  -- Group
  local grp = add(AceGUI:Create("Dropdown"), 0.5)
  grp:SetLabel(L["Group"])
  grp:SetList(groupList())
  grp:SetValue(v.g)
  grp:SetDisabled(ev ~= nil)
  grp:SetCallback("OnValueChanged", function(_, _, key) v.g = key end)

  -- Category + activity
  local cat = add(AceGUI:Create("Dropdown"), 0.5)
  cat:SetLabel(L["Type"])
  cat:SetList(categoryList())
  cat:SetValue(v.cat)

  local act = add(AceGUI:Create("Dropdown"), "full")
  act:SetLabel(L["Activity"])

  -- Date / time / duration
  local date = add(AceGUI:Create("EditBox"), 0.33)
  date:SetLabel(L["Date (YYYY-MM-DD)"])
  date:SetText(U.FormatDate(v.startDay))
  date:DisableButton(true)
  local time = add(AceGUI:Create("EditBox"), 0.33)
  time:SetLabel(L["Time (HH:MM)"])
  time:SetText(U.FormatTime(v.startMin))
  time:DisableButton(true)
  local dur = add(AceGUI:Create("Slider"), 0.33)
  dur:SetLabel(L["Duration (min)"])
  dur:SetSliderValues(15, 480, 15)
  dur:SetValue(v.dur)
  dur:SetCallback("OnValueChanged", function(_, _, val) v.dur = math.floor(val) end)

  -- Size and roles
  local size = add(AceGUI:Create("Slider"), 0.25)
  size:SetLabel(L["Players (0 = any)"])
  size:SetSliderValues(0, 40, 1)
  local caps = {}
  for _, role in ipairs({ "tank", "heal", "dps" }) do
    local s = add(AceGUI:Create("Slider"), 0.25)
    s:SetLabel(L[UI.ROLE_LABELS[role]] .. " " .. L["(0 = any)"])
    s:SetSliderValues(0, 40, 1)
    s:SetValue(v.caps[role] or 0)
    s:SetCallback("OnValueChanged", function(_, _, val) v.caps[role] = math.floor(val) end)
    caps[role] = s
  end
  size:SetValue(v.size or 0)
  size:SetCallback("OnValueChanged", function(_, _, val) v.size = math.floor(val) end)

  local function applyActivity(id)
    local a = A.Get(id)
    v.act = a and a.id or nil
    if a then
      v.size = a.size
      size:SetValue(a.size)
      for role, s in pairs(caps) do
        v.caps[role] = a.caps[role]
        s:SetValue(a.caps[role])
      end
      local name = L[a.name]
      if v.title == "" or widgets.autoTitle == v.title then
        v.title = name
        widgets.autoTitle = name
        title:SetText(name)
      end
    end
  end

  local function refreshActivities()
    fillActivities(act, v.cat)
    act:SetValue(v.act or "custom")
  end
  refreshActivities()
  cat:SetCallback("OnValueChanged", function(_, _, key)
    v.cat = key
    v.act = nil
    local def = A.Default(key)
    if def then applyActivity(def.id) end
    refreshActivities()
  end)
  act:SetCallback("OnValueChanged", function(_, _, key) applyActivity(key) end)
  Editor.widgets = { title = title, cat = cat, act = act, size = size } -- for tests

  -- Recurrence
  local head = add(AceGUI:Create("Heading"), "full")
  head:SetText(L["Repeat"])

  local recType = add(AceGUI:Create("Dropdown"), 0.4)
  recType:SetLabel(L["Repeat"])
  recType:SetList({ none = L["One-time"], daily = L["Daily"], weekly = L["Weekly"], monthly = L["Monthly"] },
    { "none", "daily", "weekly", "monthly" })
  recType:SetValue(v.rec.type)

  local interval = add(AceGUI:Create("Slider"), 0.3)
  interval:SetLabel(L["Every N (days/weeks/months)"])
  interval:SetSliderValues(1, 12, 1)
  interval:SetValue(v.rec.interval or 1)
  interval:SetCallback("OnValueChanged", function(_, _, val) v.rec.interval = math.floor(val) end)

  local monthMode = add(AceGUI:Create("Dropdown"), 0.3)
  monthMode:SetLabel(L["Monthly on"])
  monthMode:SetList({ day = L["Same day of month"], nth = L["Same weekday (e.g. 2nd Thu)"] }, { "day", "nth" })
  monthMode:SetValue(v.rec.monthMode or "day")
  monthMode:SetCallback("OnValueChanged", function(_, _, key) v.rec.monthMode = key end)

  local dayBoxes = {}
  for wd = 1, 7 do
    local cb = add(AceGUI:Create("CheckBox"), 0.14)
    cb:SetLabel(L[MC.WEEKDAYS[wd]])
    cb:SetValue(v.rec.days[wd] == true)
    cb:SetCallback("OnValueChanged", function(_, _, val) v.rec.days[wd] = val or nil end)
    dayBoxes[wd] = cb
  end

  local endType = add(AceGUI:Create("Dropdown"), 0.5)
  endType:SetLabel(L["Ends"])
  endType:SetList({ never = L["Never"], ["until"] = L["On date"], count = L["After N times"] }, { "never", "until", "count" })
  endType:SetValue(v.rec.endType or "never")
  local endValue = add(AceGUI:Create("EditBox"), 0.5)
  endValue:SetLabel(L["End date (YYYY-MM-DD) or count"])
  endValue:DisableButton(true)
  if v.rec.endType == "until" and v.rec.untilDay then
    endValue:SetText(U.FormatDate(v.rec.untilDay))
  elseif v.rec.endType == "count" then
    endValue:SetText(tostring(v.rec.count or 4))
  end

  local function refreshRecurrence()
    local t = v.rec.type
    interval:SetDisabled(t == "none")
    monthMode:SetDisabled(t ~= "monthly")
    for _, cb in ipairs(dayBoxes) do cb:SetDisabled(t ~= "weekly") end
    endType:SetDisabled(t == "none")
    endValue:SetDisabled(t == "none" or v.rec.endType == "never")
  end
  recType:SetCallback("OnValueChanged", function(_, _, key) v.rec.type = key; refreshRecurrence() end)
  endType:SetCallback("OnValueChanged", function(_, _, key) v.rec.endType = key; refreshRecurrence() end)
  refreshRecurrence()

  -- Description
  local desc = add(AceGUI:Create("MultiLineEditBox"), "full")
  desc:SetLabel(L["Description"])
  desc:SetNumLines(4)
  desc:SetMaxLetters(500)
  desc:SetText(v.desc or "")
  desc:DisableButton(true)
  desc:SetCallback("OnTextChanged", function(_, _, t) v.desc = t end)

  local err = add(AceGUI:Create("Label"), "full")
  err:SetColor(1, 0.3, 0.3)

  local save = add(AceGUI:Create("Button"), 0.5)
  save:SetText(ev and L["Save changes"] or L["Create event"])
  local cancel = add(AceGUI:Create("Button"), 0.5)
  cancel:SetText(L["Cancel"])
  cancel:SetCallback("OnClick", function() f:Hide() end)

  save:SetCallback("OnClick", function()
    local startDay = U.ParseDate(date:GetText())
    local startMin = U.ParseTime(time:GetText())
    v.title = strtrim(title:GetText() or "")
    if v.title == "" then return err:SetText(L["Please enter a title."]) end
    if not v.g then return err:SetText(L["Please choose a group."]) end
    if not startDay then return err:SetText(L["Invalid date. Use YYYY-MM-DD."]) end
    if not startMin then return err:SetText(L["Invalid time. Use HH:MM."]) end

    local rec
    if v.rec.type ~= "none" then
      rec = { type = v.rec.type, interval = v.rec.interval or 1, endType = v.rec.endType or "never" }
      if rec.type == "weekly" then
        local days, any = {}, false
        for wd = 1, 7 do if v.rec.days[wd] then days[wd] = true; any = true end end
        if not any then days[U.Weekday(startDay)] = true end
        rec.days = days
      elseif rec.type == "monthly" then
        rec.monthMode = v.rec.monthMode or "day"
      end
      if rec.endType == "until" then
        rec.untilDay = U.ParseDate(endValue:GetText())
        if not rec.untilDay or rec.untilDay < startDay then
          return err:SetText(L["Invalid end date."])
        end
      elseif rec.endType == "count" then
        rec.count = tonumber(endValue:GetText())
        if not rec.count or rec.count < 1 or rec.count > 500 then
          return err:SetText(L["Invalid number of repetitions (1-500)."])
        end
        rec.count = math.floor(rec.count)
      end
    end

    local fields = {
      g = v.g, title = v.title, cat = v.cat, act = v.act,
      size = v.size or 0,
      caps = { tank = v.caps.tank or 0, heal = v.caps.heal or 0, dps = v.caps.dps or 0 },
      startDay = startDay, startMin = startMin, dur = v.dur or 120,
      rec = rec,
      desc = (v.desc and strtrim(v.desc) ~= "") and v.desc:sub(1, 500) or nil,
    }
    -- Moving the series start invalidates cancelled dates before it; keep the rest.
    if ev and ev.exceptions then
      local ex = {}
      for d in pairs(ev.exceptions) do if d >= startDay then ex[d] = true end end
      fields.exceptions = ex
    end
    local saved, why = ns.Store:SaveEvent(fields, ev and ev.id)
    if not saved then return err:SetText(L["Could not save: "] .. tostring(why)) end
    MC:Print(ev and L["Event updated."] or L["Event created and sent to the group."])
    f:Hide()
    local nextDay = R.NextOccurrence(saved, math.max(MC:Today(), saved.startDay), 400) or saved.startDay
    UI.Detail:Open(saved.id, nextDay)
  end)
end
