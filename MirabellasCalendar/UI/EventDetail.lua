-- Event details: info, my sign-up, roster by role, organizer tools.
local _, ns = ...
local MC, U, L, UI, R, S, M = ns.MC, ns.Util, ns.L, ns.UI, ns.Recurrence, ns.Signups, ns.Model
local AceGUI = LibStub("AceGUI-3.0")
local Detail = {}
UI.Detail = Detail

local window
local current = { id = nil, day = nil }
local form = { role = nil, note = nil, removeWho = nil, as = nil }

local function add(parent, w, width)
  if width == "full" then w:SetFullWidth(true) elseif width then w:SetRelativeWidth(width) end
  parent:AddChild(w)
  return w
end

local function label(parent, text, width, font)
  local l = add(parent, AceGUI:Create("Label"), width or "full")
  l:SetText(text)
  if font then l:SetFontObject(font) end
  return l
end

local function btn(parent, text, width, onClick, disabled)
  local b = add(parent, AceGUI:Create("Button"), width)
  b:SetText(text)
  b:SetCallback("OnClick", onClick)
  if disabled then b:SetDisabled(true) end
  return b
end

local function names(list, withRole)
  local out = {}
  for _, p in ipairs(list) do
    local s = UI.ClassName(p.name, p.e.c)
    if withRole then s = UI.RoleIcon(p.e.r) .. s end
    if p.e.n then s = s .. " |cff999999(" .. p.e.n .. ")|r" end
    if p.e.by ~= p.name then s = s .. " |cff999999[" .. string.format(L["by %s"], U.ShortName(p.e.by)) .. "]|r" end
    out[#out + 1] = s
  end
  return #out > 0 and table.concat(out, ", ") or "|cff777777-|r"
end

local function render()
  local f = window
  if not f then return end
  f:ReleaseChildren()
  local ev = ns.Store:Get(current.id)
  if not ev then
    f:SetTitle(MC.TITLE)
    local scroll = AceGUI:Create("SimpleGroup")
    f:AddChild(scroll)
    label(scroll, L["This event no longer exists."])
    return
  end
  local day = current.day
  local key = M.OccKey(ev.id, day)
  local entries = ns.Store:Entries(key)
  local res = S.Compute(entries, ev.caps, ev.size)
  local me = MC:Me()
  local myName, mine = ns.Store:MyEntry(key)
  myName = myName or me
  local canEdit = ns.Groups:CanEditEvent(ev)
  local g = ns.Groups:Get(ev.g)

  f:SetTitle(ev.title)
  local startEpoch = MC:OccStart(ev, day)
  local now = MC:Now()
  local status
  if now > startEpoch + ev.dur * 60 then status = L["Finished"]
  elseif now >= startEpoch then status = L["In progress"]
  else
    local mins = math.floor((startEpoch - now) / 60)
    status = mins < 120 and string.format(L["Starts in %d min"], mins)
      or string.format(L["Starts in %d h"], math.floor(mins / 60))
  end
  f:SetStatusText(status)

  local scroll = AceGUI:Create("ScrollFrame")
  scroll:SetLayout("Flow")
  f:AddChild(scroll)

  -- Info
  local act = UI.ActivityText(ev)
  label(scroll, ns.Notify:CatText(ev.cat) .. (act and ("  -  " .. act) or ""), "full", GameFontNormalLarge)
  label(scroll, string.format("|cffffd100%s|r %s   |cffffd100%s|r %s",
    L["When:"], MC:FormatOcc(ev, day), L["Duration:"], string.format(L["%d min"], ev.dur)))
  label(scroll, string.format("|cffffd100%s|r %s   |cffffd100%s|r %s",
    L["Repeats:"], UI.RecurrenceText(ev), L["Group:"], g and g.name or "?"))
  label(scroll, string.format("|cffffd100%s|r %s   |cffffd100%s|r %s",
    L["Organizer:"], U.ShortName(ev.creator), L["Players:"],
    (ev.size or 0) > 0 and string.format("%d/%d", res.confirmed, ev.size) or tostring(res.confirmed)))
  if ev.desc and ev.desc ~= "" then
    label(scroll, "|cffffd100" .. L["Description:"] .. "|r " .. ev.desc)
  end

  -- Occurrence navigation for series
  if R.IsRecurring(ev) then
    local prevDay = R.Occurrences(ev, day - 400, day - 1)
    prevDay = prevDay[#prevDay]
    local nextDay = R.NextOccurrence(ev, day + 1, 400)
    btn(scroll, "< " .. L["Previous"], 0.33, function() Detail:Open(ev.id, prevDay) end, not prevDay)
    local mid = label(scroll, "  " .. U.FormatDate(day), 0.33)
    mid:SetJustifyH("CENTER")
    btn(scroll, L["Next"] .. " >", 0.33, function() Detail:Open(ev.id, nextDay) end, not nextDay)
  end

  -- My sign-up
  local h = add(scroll, AceGUI:Create("Heading"), "full")
  h:SetText(L["Your sign-up"])
  local myState = S.PlayerState(res, myName)
  local stateText = ({
    confirmed = "|cff55ff55" .. L["Signed up"] .. "|r",
    bench = "|cffffcc00" .. L["Bench (role or raid full)"] .. "|r",
    maybe = "|cffffcc00" .. L["Maybe"] .. "|r",
    no = "|cff999999" .. L["Declined"] .. "|r",
  })[myState or ""] or ("|cffff5555" .. L["No answer yet"] .. "|r")
  if myState and myName ~= me then
    stateText = stateText .. "  " .. string.format(L["as %s"], UI.ClassName(myName, mine and mine.c))
  end
  label(scroll, L["Status:"] .. " " .. stateText)

  -- Which of my characters (me + confirmed alts) to sign up
  local chars = ns.Alts:Mine()
  if #chars > 1 then
    local a = ns.Activities.Get(ev.act)
    local minLevel = a and a.minLevel
    local list, order, tooLow = {}, {}, {}
    for _, name in ipairs(chars) do
      local info = ns.Alts:Info(name) or {}
      list[name] = UI.ClassName(name, info.cl) .. (info.lv and (" |cff999999" .. info.lv .. "|r") or "")
      order[#order + 1] = name
      tooLow[name] = minLevel ~= nil and info.lv ~= nil and info.lv < minLevel
    end
    if not form.as or not list[form.as] then
      form.as = (mine and myName) or me
      if tooLow[form.as] then
        for _, name in ipairs(chars) do
          if not tooLow[name] then form.as = name break end
        end
      end
    end
    local who = add(scroll, AceGUI:Create("Dropdown"), 0.4)
    who:SetLabel(L["Sign up as"])
    who:SetList(list, order)
    for name, low in pairs(tooLow) do if low then who:SetItemDisabled(name, true) end end
    who:SetValue(form.as)
    who:SetCallback("OnValueChanged", function(_, _, k) form.as = k end)
  else
    form.as = me
  end

  form.role = form.role or (mine and mine.r) or MC.db.char.lastRole or "dps"
  local role = add(scroll, AceGUI:Create("Dropdown"), #chars > 1 and 0.25 or 0.3)
  role:SetLabel(L["Role"])
  role:SetList({ tank = L["Tank"], heal = L["Healer"], dps = L["DPS"] }, { "tank", "heal", "dps" })
  role:SetValue(form.role)
  role:SetCallback("OnValueChanged", function(_, _, k) form.role = k end)
  local note = add(scroll, AceGUI:Create("EditBox"), #chars > 1 and 0.35 or 0.7)
  note:SetLabel(L["Note (optional)"])
  note:SetMaxLetters(120)
  note:DisableButton(true)
  note:SetText(form.note or (mine and mine.n) or "")
  note:SetCallback("OnTextChanged", function(_, _, t) form.note = t end)

  local finished = now > startEpoch + ev.dur * 60
  local function answer(st)
    MC.db.char.lastRole = form.role
    ns.Store:SetSignup(key, st, form.role, form.note, form.as)
  end
  btn(scroll, L["Sign up"], 0.33, function() answer("yes") end, finished)
  btn(scroll, L["Maybe"], 0.33, function() answer("maybe") end, finished)
  btn(scroll, L["Decline"], 0.33, function() answer("no") end, finished)

  -- Roster
  local rh = add(scroll, AceGUI:Create("Heading"), "full")
  rh:SetText(L["Roster"])
  for _, r in ipairs(S.ROLE_ORDER) do
    local cap = ev.caps[r] or 0
    local count = cap > 0 and string.format("%d/%d", #res.roles[r], cap) or tostring(#res.roles[r])
    label(scroll, UI.RoleIcon(r, 16) .. " |cffffd100" .. L[UI.ROLE_LABELS[r]] .. " (" .. count .. "):|r " .. names(res.roles[r]))
  end
  label(scroll, "|cffffcc00" .. L["Bench"] .. " (" .. #res.bench .. "):|r " .. names(res.bench, true))
  label(scroll, "|cffffcc00" .. L["Maybe"] .. " (" .. #res.maybe .. "):|r " .. names(res.maybe, true))
  label(scroll, "|cff999999" .. L["Declined"] .. " (" .. #res.no .. "):|r " .. names(res.no))

  -- Organizer tools
  if canEdit then
    local oh = add(scroll, AceGUI:Create("Heading"), "full")
    oh:SetText(L["Organizer"])
    btn(scroll, L["Invite signed-up players"], 0.5, function() ns.Invite:Start(ev, day) end)
    btn(scroll, L["Edit event"], 0.5, function() UI.Editor:Open(ev.id) end)
    if R.IsRecurring(ev) then
      btn(scroll, L["Cancel this date"], 0.5, function()
        Detail:Confirm(L["Cancel this date only?"], function() ns.Store:CancelOccurrence(ev.id, day) end)
      end)
    end
    btn(scroll, L["Delete event"], 0.5, function()
      Detail:Confirm(R.IsRecurring(ev) and L["Delete the whole series?"] or L["Delete this event?"], function()
        if ns.Store:DeleteEvent(ev.id) then window:Hide() end
      end)
    end)

    local people, order = {}, {}
    for name in pairs(entries) do
      people[name] = U.ShortName(name)
      order[#order + 1] = name
    end
    table.sort(order)
    if #order > 0 then
      local who = add(scroll, AceGUI:Create("Dropdown"), 0.5)
      who:SetLabel(L["Player"])
      who:SetList(people, order)
      if form.removeWho and people[form.removeWho] then who:SetValue(form.removeWho) end
      who:SetCallback("OnValueChanged", function(_, _, k) form.removeWho = k end)
      btn(scroll, L["Remove from event"], 0.25, function()
        if form.removeWho then ns.Store:SetSignupFor(key, form.removeWho, "no") end
      end)
      btn(scroll, L["Move to confirmed"], 0.25, function()
        if form.removeWho then ns.Store:SetSignupFor(key, form.removeWho, "yes") end
      end)
    end
  end
end

-- Small yes/no confirmation using an AceGUI window (avoids StaticPopup taint)
local confirmWindow

function Detail:Confirm(text, onYes)
  -- Only one confirmation at a time
  if confirmWindow then confirmWindow:Hide() end
  local c = AceGUI:Create("Window")
  confirmWindow = c
  c:SetTitle(MC.TITLE)
  c:SetWidth(320)
  c:SetHeight(130)
  c:SetLayout("Flow")
  c:EnableResize(false)
  c:SetCallback("OnClose", function(w)
    if confirmWindow == w then confirmWindow = nil end
    AceGUI:Release(w)
  end)
  local l = AceGUI:Create("Label")
  l:SetFullWidth(true)
  l:SetText(text)
  c:AddChild(l)
  local yes = AceGUI:Create("Button")
  yes:SetText(L["Yes"])
  yes:SetRelativeWidth(0.5)
  yes:SetCallback("OnClick", function() onYes(); c:Hide() end)
  c:AddChild(yes)
  local no = AceGUI:Create("Button")
  no:SetText(L["No"])
  no:SetRelativeWidth(0.5)
  no:SetCallback("OnClick", function() c:Hide() end)
  c:AddChild(no)
  -- Above every other window (event windows use FULLSCREEN_DIALOG), centered.
  -- AceGUI resets the strata when this pooled frame is reused, so this is safe.
  c.frame:SetFrameStrata("TOOLTIP")
  c.frame:ClearAllPoints()
  c.frame:SetPoint("CENTER", UIParent, "CENTER", 0, 120)
  c.frame:Raise()
  UI.Opaque(c.frame, 4)
end

function Detail:Open(id, day)
  if not id then return end
  local ev = ns.Store:Get(id)
  if ev and not day then day = R.NextOccurrence(ev, MC:Today(), 400) or ev.startDay end
  if current.id ~= id or current.day ~= day then
    form.note, form.removeWho = nil, nil
    form.role, form.as = nil, nil
  end
  current.id, current.day = id, day
  if ev then
    MC.db.char.seen[id] = true
    ns.Notify:MarkViewed(id)
  end
  if not window then
    local f = AceGUI:Create("Frame")
    f:SetWidth(560)
    f:SetHeight(600)
    f:SetLayout("Fill")
    f:SetCallback("OnClose", function(w) AceGUI:Release(w); window = nil end)
    window = f
  end
  UI.Opaque(window.frame)
  render()
end

function Detail:Refresh()
  if window then
    local scroll = window.children and window.children[1]
    local st = scroll and (scroll.status or scroll.localstatus)
    local pos = st and st.scrollvalue
    render()
    local newScroll = window.children and window.children[1]
    if pos and newScroll and newScroll.SetScroll then newScroll:SetScroll(pos) end
  end
end
