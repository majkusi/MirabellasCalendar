local _, ns = ...
local MC, U, L = ns.MC, ns.Util, ns.L
local UI = {}
ns.UI = UI

UI.ROLE_LABELS = { tank = "Tank", heal = "Healer", dps = "DPS" }
local ROLE_ATLAS = { tank = "roleicon-tiny-tank", heal = "roleicon-tiny-healer", dps = "roleicon-tiny-dps" }

function UI.RoleIcon(role, size)
  size = size or 14
  return string.format("|A:%s:%d:%d|a", ROLE_ATLAS[role] or ROLE_ATLAS.dps, size, size)
end

function UI.ClassName(name, classFile)
  local short = U.ShortName(name)
  if name and not MC:Realmless() and not name:find("-" .. MC:Realm(), 1, true) then
    short = short .. "*" -- other realm
  end
  local c = classFile and (C_ClassColor and C_ClassColor.GetClassColor(classFile) or RAID_CLASS_COLORS[classFile])
  if c and c.GenerateHexColor then return "|c" .. c:GenerateHexColor() .. short .. "|r" end
  if c and c.colorStr then return "|c" .. c.colorStr .. short .. "|r" end
  return short
end

-- Human-readable recurrence summary
function UI.RecurrenceText(ev)
  local r = ev.rec
  if not r or r.type == "none" then return L["One-time"] end
  local every = (r.interval or 1) > 1 and string.format(L["every %d"], r.interval) .. " " or ""
  local s
  if r.type == "daily" then
    s = every ~= "" and every .. L["days"] or L["Daily"]
  elseif r.type == "weekly" then
    local days = {}
    for wd = 1, 7 do if r.days and r.days[wd] then days[#days + 1] = L[MC.WEEKDAYS[wd]] end end
    if #days == 0 then days[1] = L[MC.WEEKDAYS[U.Weekday(ev.startDay)]] end
    s = (every ~= "" and every .. L["weeks"] or L["Weekly"]) .. " (" .. table.concat(days, ", ") .. ")"
  else
    s = every ~= "" and every .. L["months"] or L["Monthly"]
    if r.monthMode == "nth" then s = s .. " (" .. L["same weekday"] .. ")" end
  end
  if r.endType == "until" and r.untilDay then
    s = s .. ", " .. string.format(L["until %s"], U.FormatDate(r.untilDay))
  elseif r.endType == "count" and r.count then
    s = s .. ", " .. string.format(L["%d times"], r.count)
  end
  return s
end

function UI.ActivityText(ev)
  local a = ns.Activities.Get(ev.act)
  return a and a.name or nil
end

-- Sets a button's text and resizes it to fit (padding for the button edges).
function UI.FitButton(button, text, minWidth, maxWidth)
  button:SetText(text)
  local fs = button:GetFontString()
  local w = (fs and fs:GetStringWidth() or 0) + 24
  w = math.max(minWidth or 0, w)
  if maxWidth then w = math.min(maxWidth, w) end
  button:SetWidth(w)
end

-- Solid background behind a window so nothing underneath shows through.
-- AceGUI frames are pooled and shared with other addons, so the texture is
-- hidden again whenever the frame hides (released frames are hidden).
function UI.Opaque(frame, inset)
  if not frame then return end
  local bg = frame.mcalOpaqueBg
  if not bg then
    bg = frame:CreateTexture(nil, "BACKGROUND", nil, -7)
    bg:SetColorTexture(0.05, 0.05, 0.07, 0.97)
    frame.mcalOpaqueBg = bg
    frame:HookScript("OnHide", function() bg:Hide() end)
  end
  inset = inset or 6
  bg:ClearAllPoints()
  bg:SetPoint("TOPLEFT", inset, -inset)
  bg:SetPoint("BOTTOMRIGHT", -inset, inset)
  bg:Show()
end

-- Re-render open windows when data changes (coalesced)
local refreshPending
function UI.RequestRefresh()
  if refreshPending then return end
  refreshPending = MC:ScheduleTimer(function()
    refreshPending = nil
    if UI.Main and UI.Main.Refresh then UI.Main:Refresh() end
    if UI.Detail and UI.Detail.Refresh then UI.Detail:Refresh() end
    if UI.Groups and UI.Groups.Refresh then UI.Groups:Refresh() end
  end, 0.3)
end

MC:On("MC_DATA_CHANGED", UI.RequestRefresh)
MC:On("MC_GROUPS_CHANGED", UI.RequestRefresh)
