-- Groups window: pick a group, share/regenerate its code, handle join
-- requests, manage members/guests/officers, create or join groups.
-- The "Members" tab lists everyone in the group: who uses the addon (with
-- their linked alts on one line) and who doesn't.
local _, ns = ...
local MC, U, L, UI = ns.MC, ns.Util, ns.L, ns.UI
local AceGUI = LibStub("AceGUI-3.0")
local Panel = {}
UI.Groups = Panel

local window
local selected
local tab = "group"
local inputs = { newName = "", joinCode = "" }

local function add(parent, w, width)
  if width == "full" then w:SetFullWidth(true) elseif width then w:SetRelativeWidth(width) end
  parent:AddChild(w)
  return w
end

local function label(parent, text, width)
  local l = add(parent, AceGUI:Create("Label"), width or "full")
  l:SetText(text)
  return l
end

local function btn(parent, text, width, onClick)
  local b = add(parent, AceGUI:Create("Button"), width)
  b:SetText(text)
  b:SetCallback("OnClick", onClick)
  return b
end

local function heading(parent, text)
  local h = add(parent, AceGUI:Create("Heading"), "full")
  h:SetText(text)
end

local function sortedNames(set)
  local out = {}
  for n in pairs(set or {}) do out[#out + 1] = n end
  table.sort(out)
  return out
end

local function renderGroup(scroll, g)
  local gid = g.id
  local G = ns.Groups
  local amAdmin = G:AmAdmin(gid)
  local isMyGuild = g.kind == "guild" and gid == G:MyGuildId()

  local kind = g.kind == "guild" and L["Guild"] or L["Custom group"]
  label(scroll, string.format("|cffffd100%s|r %s   |cffffd100%s|r %s", L["Type:"], kind,
    L["You are:"], amAdmin and L["officer"] or (G:IsGuest(gid, MC:Me()) and L["guest"] or L["member"])))
  if g.kind == "guild" then
    label(scroll, string.format("|cffffd100%s|r %d   |cffffd100%s|r %d",
      L["Guests:"], U.Count(g.guests), L["Online with addon:"], #G:Online(gid)))
  else
    label(scroll, string.format("|cffffd100%s|r %d   |cffffd100%s|r %d",
      L["Members:"], U.Count(g.members), L["Online with addon:"], #G:Online(gid)))
  end

  -- Join code
  heading(scroll, L["Join code"])
  if g.code then
    local box = add(scroll, AceGUI:Create("EditBox"), 0.5)
    box:SetLabel(L["Share this code (Ctrl+C)"])
    box:SetText(g.code)
    box:DisableButton(true)
    box:SetCallback("OnTextChanged", function(w) w:SetText(g.code) end)
    box:SetCallback("OnEnter", function(w) w.editbox:HighlightText() end)
    if amAdmin then
      btn(scroll, L["Generate new code"], 0.5, function()
        ns.UI.Detail:Confirm(L["The old code will stop working. Continue?"], function() G:GenerateCode(gid) end)
      end)
    end
    label(scroll, "|cff999999" .. L["People outside the group type /mcal join CODE. An officer must accept them."] .. "|r")
  elseif amAdmin then
    label(scroll, L["No code yet. Generate one to let people outside the guild join."])
    btn(scroll, L["Generate code"], 0.5, function() G:GenerateCode(gid) end)
  else
    label(scroll, "|cff999999" .. L["No code yet. An officer can generate one."] .. "|r")
  end

  -- Officer rank (guild master only)
  if isMyGuild and G:IsGuildMaster(gid, MC:Me()) and GuildControlGetNumRanks then
    local ranks, order = {}, {}
    for i = 1, GuildControlGetNumRanks() do
      ranks[i - 1] = GuildControlGetRankName(i)
      order[#order + 1] = i - 1
    end
    local dd = add(scroll, AceGUI:Create("Dropdown"), 0.5)
    dd:SetLabel(L["Officers: this rank and above"])
    dd:SetList(ranks, order)
    dd:SetValue(g.adminRank or 1)
    dd:SetCallback("OnValueChanged", function(_, _, k) G:SetAdminRank(gid, k) end)
  end

  -- Join requests
  local pend = MC.db.global.pending[gid]
  if amAdmin and pend and next(pend) then
    heading(scroll, L["Join requests"])
    for _, name in ipairs(sortedNames(pend)) do
      local p = pend[name]
      label(scroll, UI.ClassName(name, p.cl) .. (p.lv and (" " .. string.format(L["level %d"], p.lv)) or "")
        .. "  |cff999999" .. date("%Y-%m-%d %H:%M", p.t) .. "|r", 0.5)
      btn(scroll, L["Accept"], 0.25, function() G:AcceptJoin(gid, name) end)
      btn(scroll, L["Decline"], 0.25, function() G:DeclineJoin(gid, name) end)
    end
  end

  -- Members / guests
  local list = g.kind == "guild" and g.guests or g.members
  heading(scroll, g.kind == "guild" and L["Guests (permanent, outside the guild)"] or L["Members"])
  local names = sortedNames(list)
  if #names == 0 then label(scroll, "|cff777777" .. L["Nobody yet."] .. "|r") end
  for _, name in ipairs(names) do
    local isAdm = g.kind == "custom" and g.admins and g.admins[name]
    local online = false
    for _, n in ipairs(G:Online(gid)) do if n == name then online = true end end
    label(scroll, (online and "|TInterface\\COMMON\\Indicator-Green:14|t" or "|TInterface\\COMMON\\Indicator-Gray:14|t")
      .. U.ShortName(name)
      .. ((MC:Realmless() or name:find("-" .. MC:Realm(), 1, true)) and ""
        or (" |cff999999(" .. (name:match("-(.+)$") or "") .. ")|r"))
      .. (isAdm and (" |cffffd100[" .. L["officer"] .. "]|r") or ""), 0.5)
    if amAdmin and name ~= MC:Me() then
      if g.kind == "custom" then
        btn(scroll, isAdm and L["Remove officer"] or L["Make officer"], 0.25, function() G:SetAdmin(gid, name, not isAdm) end)
      else
        label(scroll, "", 0.25)
      end
      btn(scroll, L["Remove"], 0.25, function()
        ns.UI.Detail:Confirm(string.format(L["Remove %s from the group?"], U.ShortName(name)), function()
          G:RemoveMember(gid, name)
        end)
      end)
    else
      label(scroll, "", 0.5)
    end
  end

  if not isMyGuild then
    heading(scroll, "")
    btn(scroll, L["Leave group"], 0.5, function()
      ns.UI.Detail:Confirm(string.format(L["Leave %s?"], g.name), function()
        G:Leave(gid)
        selected = nil
      end)
    end)
  end
end

local function ago(t)
  local d = math.max(0, MC:Now() - (t or 0))
  if d < 3600 then return string.format(L["%d min ago"], math.floor(d / 60)) end
  if d < 86400 then return string.format(L["%d h ago"], math.floor(d / 3600)) end
  return string.format(L["%d d ago"], math.floor(d / 86400))
end

local DOT_ON = "|TInterface\\COMMON\\Indicator-Green:14|t"
local DOT_OFF = "|TInterface\\COMMON\\Indicator-Gray:14|t"

local function charText(c, withDot)
  local s = (withDot and (c.online and DOT_ON or DOT_OFF) or "") .. UI.ClassName(c.name, c.cl)
  if c.lv then s = s .. " |cff999999" .. c.lv .. "|r" end
  if c.officer then s = s .. " |cffffd100[" .. L["officer"] .. "]|r" end
  if c.guest then s = s .. " |cff66ccff[" .. L["guest"] .. "]|r" end
  if not c.member then s = s .. " |cff777777(" .. L["not in the group"] .. ")|r" end
  return s
end

local function renderMembers(scroll, g)
  local G = ns.Groups
  local o = G:Overview(g.id)
  local chars = 0
  for _, p in ipairs(o.withAddon) do chars = chars + #p.chars end
  local guestView = g.kind == "guild" and g.id ~= G:MyGuildId()

  heading(scroll, string.format(L["With the addon: %d people (%d characters)"], #o.withAddon, chars))
  label(scroll, "|cff999999" .. L["Characters joined with + belong to the same person (linked alts)."] .. "|r")
  for _, p in ipairs(o.withAddon) do
    local parts = {}
    for i, c in ipairs(p.chars) do parts[#parts + 1] = charText(c, i == 1) end
    local line = table.concat(parts, "  |cffffd100+|r  ")
    if not p.online and p.seen then line = line .. "  |cff999999" .. string.format(L["seen %s"], ago(p.seen)) .. "|r" end
    label(scroll, line)
  end

  heading(scroll, string.format(L["Without the addon: %d characters"], #o.without))
  if guestView then
    label(scroll, "|cff999999" .. L["Only guild members can see the whole guild."] .. "|r")
  elseif #o.without == 0 then
    label(scroll, "|cff777777" .. L["Nobody - everyone has the addon!"] .. "|r")
  else
    -- In chunks: one huge text block can be cut off or mis-measured
    local lines = {}
    for i, c in ipairs(o.without) do
      lines[#lines + 1] = charText(c, true)
      if #lines == 25 or i == #o.without then
        label(scroll, table.concat(lines, "\n"))
        lines = {}
      end
    end
  end
end

local render

-- Fills the selected tab. Like AceConfigDialog, the scroll frame is created
-- inside OnGroupSelected, once the tab's content area has its final size.
-- Scroll position per tab and group, kept across refreshes
local scrollStatus = {}

local function fillTab(container)
  container:ReleaseChildren()
  container:SetLayout("Fill")

  local groups = ns.Groups:MyGroups()
  local list, order = {}, {}
  for _, g in ipairs(groups) do
    list[g.id] = g.name .. (g.kind == "guild" and (" (" .. L["guild"] .. ")") or "")
    order[#order + 1] = g.id
  end
  if selected and not list[selected] then selected = nil end
  selected = selected or order[1]

  local scroll = AceGUI:Create("ScrollFrame")
  scroll:SetLayout("Flow")
  local key = tab .. "|" .. tostring(selected)
  scrollStatus[key] = scrollStatus[key] or {}
  scroll:SetStatusTable(scrollStatus[key])
  container:AddChild(scroll)

  if #order > 0 then
    local dd = add(scroll, AceGUI:Create("Dropdown"), "full")
    dd:SetLabel(L["Group"])
    dd:SetList(list, order)
    dd:SetValue(selected)
    dd:SetCallback("OnValueChanged", function(_, _, k) selected = k; fillTab(container) end)
    if tab == "members" then
      renderMembers(scroll, ns.Groups:Get(selected))
      return
    end
    renderGroup(scroll, ns.Groups:Get(selected))
  else
    label(scroll, L["You are not in any group yet."])
  end

  heading(scroll, L["Create a new group (friends)"])
  local name = add(scroll, AceGUI:Create("EditBox"), 0.6)
  name:SetLabel(L["Group name"])
  name:SetMaxLetters(64)
  name:DisableButton(true)
  name:SetText(inputs.newName)
  name:SetCallback("OnTextChanged", function(_, _, t) inputs.newName = t end)
  btn(scroll, L["Create"], 0.4, function()
    local gid = ns.Groups:CreateGroup(inputs.newName)
    if gid then
      inputs.newName = ""
      selected = gid
      MC:Print(L["Group created. Share its code so friends can join."])
      fillTab(container)
    end
  end)

  heading(scroll, L["Join a group with a code"])
  local code = add(scroll, AceGUI:Create("EditBox"), 0.6)
  code:SetLabel(L["Code (XXXX-XXXX-XXXX)"])
  code:DisableButton(true)
  code:SetText(inputs.joinCode)
  code:SetCallback("OnTextChanged", function(_, _, t) inputs.joinCode = t end)
  btn(scroll, L["Send request"], 0.4, function()
    if ns.Groups:RequestJoin(inputs.joinCode) then
      inputs.joinCode = ""
      fillTab(container)
    end
  end)
  local reqs = sortedNames(MC.db.char.requests)
  if #reqs > 0 then
    label(scroll, "|cff999999" .. L["Waiting for approval:"] .. " " .. table.concat(reqs, ", ") .. "|r")
  end
end

render = function()
  if not window then return end
  window:ReleaseChildren()
  local tabs = AceGUI:Create("TabGroup")
  tabs:SetTabs({ { text = L["Group"], value = "group" }, { text = L["Members"], value = "members" } })
  tabs:SetCallback("OnGroupSelected", function(w, _, value)
    tab = value
    fillTab(w)
  end)
  window:AddChild(tabs)
  tabs:SelectTab(tab)
end

-- which: "group" | "members" (optional tab to show)
function Panel:Open(which)
  if which then tab = which end
  if not window then
    local f = AceGUI:Create("Frame")
    f:SetTitle(MC.TITLE .. " - " .. L["Groups"])
    f:SetWidth(560)
    f:SetHeight(620)
    f:SetLayout("Fill")
    f:SetCallback("OnClose", function(w) AceGUI:Release(w); window = nil end)
    window = f
  end
  UI.Opaque(window.frame)
  render()
end

function Panel:Refresh()
  if window then render() end
end
