-- Invites the confirmed (non-bench) sign-ups of an occurrence to the group,
-- converting the party to a raid when more than 5 people are needed.
local _, ns = ...
local MC, L, S, U = ns.MC, ns.L, ns.Signups, ns.Util
local Invite = {}
ns.Invite = Invite

local queue = {}
local needRaid = false

local function inviteUnit(name)
  if C_PartyInfo and C_PartyInfo.InviteUnit then
    C_PartyInfo.InviteUnit(name)
  elseif InviteUnit then
    InviteUnit(name)
  end
end

local function convertToRaid()
  if C_PartyInfo and C_PartyInfo.ConvertToRaid then
    C_PartyInfo.ConvertToRaid()
  elseif ConvertToRaid then
    ConvertToRaid()
  end
end

local function inMyGroup(full)
  local short = U.ShortName(full)
  return UnitInParty(full) or UnitInRaid(full) or UnitInParty(short) or UnitInRaid(short)
end

local function canInvite()
  if not IsInGroup() then return true end
  return UnitIsGroupLeader("player") or UnitIsGroupAssistant("player")
end

function Invite:Start(ev, day)
  if not canInvite() then
    MC:Print(L["You must be the group leader or an assistant to invite."])
    return
  end
  local res = S.Compute(ns.Store:Entries(ns.Model.OccKey(ev.id, day)), ev.caps, ev.size)
  wipe(queue)
  local me = MC:Me()
  for _, role in ipairs(S.ROLE_ORDER) do
    for _, p in ipairs(res.roles[role]) do
      if p.name ~= me and not inMyGroup(p.name) then queue[#queue + 1] = p.name end
    end
  end
  if #queue == 0 then
    MC:Print(L["Everyone who signed up is already in your group."])
    return
  end
  local total = (IsInGroup() and GetNumGroupMembers() or 1) + #queue
  needRaid = total > 5
  MC:Print(L["Inviting %d players..."], #queue)
  self:Continue()
end

function Invite:Continue()
  if #queue == 0 then return end
  if needRaid and not IsInRaid() then
    if IsInGroup() then
      if UnitIsGroupLeader("player") then convertToRaid() end
      return -- wait for GROUP_ROSTER_UPDATE
    end
    -- Not in a group yet: invite up to 4 to form a party first.
    for _ = 1, math.min(4, #queue) do inviteUnit(table.remove(queue, 1)) end
    return
  end
  local free = (IsInRaid() and 40 or 5) - math.max(1, GetNumGroupMembers())
  for _ = 1, math.min(free, #queue) do inviteUnit(table.remove(queue, 1)) end
end

function Invite:Init()
  MC:On("GROUP_ROSTER_UPDATE", function()
    if #queue > 0 then MC:ScheduleTimer(function() self:Continue() end, 0.5) end
  end)
end
