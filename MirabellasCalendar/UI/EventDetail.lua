-- Event details: info, my sign-up, roster by role, organizer tools.
local _, ns = ...
local MC, U, L, UI, R, S, M = ns.MC, ns.Util, ns.L, ns.UI, ns.Recurrence, ns.Signups, ns.Model
local AceGUI = LibStub("AceGUI-3.0")
local Detail = {}
UI.Detail = Detail

local window
local current = { id = nil, day = nil }
local form = { role = nil, note = nil, as = nil }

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

-- Someone else wrote this entry: the organizer or an officer (not the
-- player's own alt, which counts as the player).
local function changedByOther(p)
  return p.e.by ~= p.name and not ns.Alts:Linked(p.e.by, p.name)
end

local function playerText(p, withRole)
  local s = "   " .. (withRole and UI.RoleIcon(p.e.r) or "") .. UI.ClassName(p.name, p.e.c)
  if p.e.n then s = s .. " |cff999999(" .. p.e.n .. ")|r" end
  if changedByOther(p) then s = s .. " |cff999999" .. L["(changed by organizer)"] .. "|r" end
  return s
end

------------------------------------------------------------------------
-- Organizer menu for one player (click on a name in the list)
------------------------------------------------------------------------
local menuWindow

-- Actions: { title, { text, fn } ..., roles = { {text, fn, current} } }
local function playerActions(key, p)
  local roles = {}
  for _, r in ipairs(S.ROLE_ORDER) do
    roles[#roles + 1] = {
      text = L[UI.ROLE_LABELS[r]], current = p.e.r == r,
      fn = function() ns.Store:SetSignupFor(key, p.name, nil, r) end,
    }
  end
  local items = {}
  if p.e.s ~= "yes" then
    items[#items + 1] = { text = L["Mark as signed up"], fn = function() ns.Store:SetSignupFor(key, p.name, "yes") end }
  end
  items[#items + 1] = { text = L["Remove from the list"], fn = function() ns.Store:SetSignupFor(key, p.name, "remove") end }
  return { title = U.ShortName(p.name), roles = roles, items = items }
end

Detail._playerActions, Detail._playerText = playerActions, playerText -- for tests

-- Native context menu where available, else a small window with buttons.
function Detail:ShowPlayerMenu(owner, actions)
  if MenuUtil and MenuUtil.CreateContextMenu then
    MenuUtil.CreateContextMenu(owner, function(_, root)
      root:CreateTitle(actions.title)
      local sub = root:CreateButton(L["Change role"])
      for _, r in ipairs(actions.roles) do
        sub:CreateButton((r.current and "|cff55ff55" or "") .. r.text .. (r.current and "|r" or ""), r.fn)
      end
      for _, it in ipairs(actions.items) do root:CreateButton(it.text, it.fn) end
    end)
    return
  end
  if menuWindow then menuWindow:Hide() end
  local w = AceGUI:Create("Window")
  menuWindow = w
  w:SetTitle(actions.title)
  w:SetWidth(260)
  w:SetHeight(150)
  w:SetLayout("Flow")
  w:EnableResize(false)
  w:SetCallback("OnClose", function(win)
    if menuWindow == win then menuWindow = nil end
    AceGUI:Release(win)
  end)
  local l = AceGUI:Create("Label")
  l:SetFullWidth(true)
  l:SetText(L["Change role"] .. ":")
  w:AddChild(l)
  for _, r in ipairs(actions.roles) do
    local b = AceGUI:Create("Button")
    b:SetText(r.text)
    b:SetRelativeWidth(0.33)
    b:SetDisabled(r.current)
    b:SetCallback("OnClick", function() r.fn(); w:Hide() end)
    w:AddChild(b)
  end
  for _, it in ipairs(actions.items) do
    local b = AceGUI:Create("Button")
    b:SetText(it.text)
    b:SetRelativeWidth(0.5)
    b:SetCallback("OnClick", function() it.fn(); w:Hide() end)
    w:AddChild(b)
  end
  w.frame:SetFrameStrata("TOOLTIP")
  w.frame:ClearAllPoints()
  local x, y
  if GetCursorPosition then x, y = GetCursorPosition() end
  local scale = UIParent:GetEffectiveScale()
  if x and y and scale and scale > 0 then
    w.frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x / scale, y / scale)
  else
    w.frame:SetPoint("CENTER", UIParent, "CENTER", 0, 120)
  end
  w.frame:Raise()
  UI.Opaque(w.frame, 4)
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

  -- Roster: one player per line; the organizer clicks a name for actions
  local rh = add(scroll, AceGUI:Create("Heading"), "full")
  rh:SetText(L["Roster"])
  if canEdit then
    label(scroll, "|cff999999" .. L["Click a player to change their role or take them off the list."] .. "|r")
  end
  local function section(title, list, withRole)
    label(scroll, title)
    if #list == 0 then label(scroll, "   |cff777777-|r") end
    for _, p in ipairs(list) do
      local il = add(scroll, AceGUI:Create("InteractiveLabel"), "full")
      il:SetText(playerText(p, withRole))
      if canEdit then
        il:SetHighlight("Interface\\QuestFrame\\UI-QuestTitleHighlight")
        il:SetCallback("OnClick", function(w) Detail:ShowPlayerMenu(w.frame, playerActions(key, p)) end)
      end
      if changedByOther(p) then
        il:SetCallback("OnEnter", function(w)
          GameTooltip:SetOwner(w.frame, "ANCHOR_TOPLEFT")
          GameTooltip:AddLine(string.format(L["%s changed this sign-up."], U.ShortName(p.e.by)), 1, 1, 1)
          GameTooltip:Show()
        end)
        il:SetCallback("OnLeave", function() GameTooltip:Hide() end)
      end
    end
  end
  for _, r in ipairs(S.ROLE_ORDER) do
    local cap = ev.caps[r] or 0
    local count = cap > 0 and string.format("%d/%d", #res.roles[r], cap) or tostring(#res.roles[r])
    section(UI.RoleIcon(r, 16) .. " |cffffd100" .. L[UI.ROLE_LABELS[r]] .. " (" .. count .. ")|r", res.roles[r])
  end
  section("|cffffcc00" .. L["Bench"] .. " (" .. #res.bench .. ")|r", res.bench, true)
  section("|cffffcc00" .. L["Maybe"] .. " (" .. #res.maybe .. ")|r", res.maybe, true)
  section("|cff999999" .. L["Declined"] .. " (" .. #res.no .. ")|r", res.no)

  -- Organizer tools
  if canEdit then
    local oh = add(scroll, AceGUI:Create("Heading"), "full")
    oh:SetText(L["Organizer"])
    btn(scroll, L["Invite signed-up players"], 0.5, function() ns.Invite:Start(ev, day) end)
    btn(scroll, L["Edit event"], 0.5, function() UI.Editor:Open(ev.id) end)

    local dh = add(scroll, AceGUI:Create("Heading"), "full")
    dh:SetText(L["Cancel or delete"])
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
    form.note = nil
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
