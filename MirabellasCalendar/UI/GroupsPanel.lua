-- Groups window: pick a group, share/regenerate its code, handle join
-- requests, manage members/guests/officers, create or join groups.
local _, ns = ...
local MC, U, L, UI = ns.MC, ns.Util, ns.L, ns.UI
local AceGUI = LibStub("AceGUI-3.0")
local Panel = {}
UI.Groups = Panel

local window
local selected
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
      .. (name:find("-" .. MC:Realm(), 1, true) and "" or (" |cff999999(" .. (name:match("-(.+)$") or "") .. ")|r"))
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

local function render()
  if not window then return end
  window:ReleaseChildren()
  local scroll = AceGUI:Create("ScrollFrame")
  scroll:SetLayout("Flow")
  window:AddChild(scroll)

  local groups = ns.Groups:MyGroups()
  local list, order = {}, {}
  for _, g in ipairs(groups) do
    list[g.id] = g.name .. (g.kind == "guild" and (" (" .. L["guild"] .. ")") or "")
    order[#order + 1] = g.id
  end
  if selected and not list[selected] then selected = nil end
  selected = selected or order[1]

  if #order > 0 then
    local dd = add(scroll, AceGUI:Create("Dropdown"), "full")
    dd:SetLabel(L["Group"])
    dd:SetList(list, order)
    dd:SetValue(selected)
    dd:SetCallback("OnValueChanged", function(_, _, k) selected = k; render() end)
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
      render()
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
      render()
    end
  end)
  local reqs = sortedNames(MC.db.char.requests)
  if #reqs > 0 then
    label(scroll, "|cff999999" .. L["Waiting for approval:"] .. " " .. table.concat(reqs, ", ") .. "|r")
  end
end

function Panel:Open()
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
