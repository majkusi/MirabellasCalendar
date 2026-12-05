-- Characters on this account and alt links between characters.
--
-- Every character that logs in with the addon is recorded in the account-wide
-- list (db.global.chars). The player ticks which characters to share as alts.
-- Each shared character then publishes a "claim" listing the other shared
-- characters, written only when that character itself is logged in:
--   links[name] = { a = {[altName] = true}, ver, at, by = name }
-- Two characters count as alts of each other only when BOTH claims list each
-- other, so nobody can link a character that isn't on their own account.
-- A character may sign up its linked alts; one person keeps one spot per date.
local _, ns = ...
local MC, U, M, L = ns.MC, ns.Util, ns.Model, ns.L
local Alts = {}
ns.Alts = Alts

local MAX_ALTS = 50
local FORGET_CHAR_AFTER = 120 * 86400 -- deleted / long unused characters

local function DB() return MC.db.global end

local function sameSet(a, b)
  a, b = a or {}, b or {}
  for k in pairs(a) do if not b[k] then return false end end
  for k in pairs(b) do if not a[k] then return false end end
  return true
end

------------------------------------------------------------------------
-- This account's characters
------------------------------------------------------------------------
function Alts:Record()
  local me = MC:Me()
  local _, classFile = UnitClass("player")
  local c = DB().chars[me] or {}
  c.cl = classFile
  c.lv = UnitLevel("player")
  c.last = MC:Now()
  DB().chars[me] = c
end

function Alts:Info(name) return DB().chars[name] end

-- All characters of this account, sorted (me first)
function Alts:AccountChars()
  local me = MC:Me()
  local out = {}
  for name in pairs(DB().chars) do if name ~= me then out[#out + 1] = name end end
  table.sort(out)
  table.insert(out, 1, me)
  return out
end

function Alts:SetShared(name, on)
  local c = DB().chars[name]
  if not c then return end
  c.share = on or nil
  if self:UpdateMyClaim() then self:PublishAccount() end
  MC:Fire("MC_DATA_CHANGED", "alts")
end

------------------------------------------------------------------------
-- Claims and links
------------------------------------------------------------------------
-- Rewrites the logged-in character's claim from the shared ticks.
-- Returns true if it changed.
function Alts:UpdateMyClaim()
  local me = MC:Me()
  local c = DB().chars[me]
  local want = {}
  if c and c.share then
    for name, other in pairs(DB().chars) do
      if other.share and name ~= me then want[name] = true end
    end
  end
  local old = DB().links[me]
  if old and sameSet(old.a, want) then return false end
  if not old and not next(want) then return false end
  DB().links[me] = {
    a = want, ver = (old and old.ver or 0) + 1,
    at = math.max(MC:Now(), old and (old.at or 0) + 1 or 0), by = me,
  }
  return true
end

function Alts:Linked(a, b)
  if not a or not b or a == b then return false end
  local la, lb = DB().links[a], DB().links[b]
  return (la and lb and la.a and lb.a and la.a[b] == true and lb.a[a] == true) or false
end

-- Me plus my confirmed alts (me first, then by name)
function Alts:Mine()
  local me = MC:Me()
  local out = {}
  for name in pairs(DB().chars) do
    if self:Linked(me, name) then out[#out + 1] = name end
  end
  table.sort(out)
  table.insert(out, 1, me)
  return out
end

function Alts:IsMine(name)
  return name == MC:Me() or self:Linked(MC:Me(), name)
end

-- For the options list: "off" | "me" | "ok" | "login" | "shareme"
function Alts:Status(name)
  local c = DB().chars[name]
  if not (c and c.share) then return "off" end
  local me = MC:Me()
  if name == me then return "me" end
  local mine = DB().chars[me]
  if not (mine and mine.share) then return "shareme" end
  if self:Linked(me, name) then return "ok" end
  return "login"
end

function Alts:ValidClaim(name, cl)
  if type(name) ~= "string" or #name > 64 or type(cl) ~= "table" then return false end
  if cl.by ~= name or type(cl.ver) ~= "number" or type(cl.at) ~= "number" then return false end
  if type(cl.a) ~= "table" then return false end
  local n = 0
  for k, v in pairs(cl.a) do
    if type(k) ~= "string" or #k > 64 or v ~= true or k == name then return false end
    n = n + 1
    if n > MAX_ALTS then return false end
  end
  return true
end

-- A claim received from the network (sender = who handed it to me).
-- Claims of this account's own characters are only ever written by those
-- characters' own logins. A claim heard from its owner directly is kept over
-- any copy passed on by others, so a relayed copy cannot overwrite it.
function Alts:ApplyClaim(name, cl, sender)
  if DB().chars[name] then return false end
  if not self:ValidClaim(name, cl) then return false end
  local direct = sender == name
  local old = DB().links[name]
  if old then
    if old.direct and not direct then return false end
    if not M.IsNewer(cl, old) and not (direct and not old.direct) then return false end
  end
  local copy = { a = U.CopyTable(cl.a), ver = cl.ver, at = cl.at, by = cl.by, direct = direct or nil }
  DB().links[name] = copy
  self:ScheduleAutoAccept()
  MC:Fire("MC_DATA_CHANGED", "alts")
  return true
end

-- Which claims belong in a group's sync: members, people in its sign-ups
-- (players and writers), and alts linked to a member.
function Alts:RelevantClaims(gid, signupNames)
  local Groups = ns.Groups
  local out = {}
  for name, cl in pairs(DB().links) do
    local relevant = Groups:IsMember(gid, name) or (signupNames and signupNames[name])
    if not relevant and cl.a then
      for alt in pairs(cl.a) do
        if Groups:IsMember(gid, alt) and self:Linked(name, alt) then relevant = true break end
      end
    end
    if relevant then out[name] = cl end
  end
  return out
end

-- Claims of this account's characters, sent when the ticks change
function Alts:AccountClaims()
  local out = {}
  for name in pairs(DB().chars) do
    if DB().links[name] then out[name] = true end
  end
  return out
end

function Alts:PublishAccount()
  local names = self:AccountClaims()
  if not next(names) then return end
  for _, g in ipairs(ns.Groups:MyGroups()) do ns.Comm:PublishClaims(g.id, names) end
end

------------------------------------------------------------------------
-- Officers automatically accept confirmed alts of accepted guests
-- (guild group) and members (custom groups).
------------------------------------------------------------------------
function Alts:AutoAccept()
  local Groups = ns.Groups
  for _, g in ipairs(Groups:MyGroups()) do
    if Groups:AmAdmin(g.id) then
      local field = g.kind == "guild" and "guests" or "members"
      local add, of = {}, {}
      for x in pairs(g[field] or {}) do
        local cl = DB().links[x]
        for y in pairs(cl and cl.a or {}) do
          if not add[y] and not Groups:IsMember(g.id, y) and not (g.removed and g.removed[y])
            and self:Linked(x, y) then
            add[y] = true
            of[#of + 1] = { y, x }
          end
        end
      end
      if #of > 0 then
        local ok = Groups:UpdateRoster(g.id, function(r)
          r[field] = r[field] or {}
          for y in pairs(add) do r[field][y] = true end
        end)
        if ok then
          for _, p in ipairs(of) do
            MC:Print(L["%s joined %s as an alt of %s."], U.ShortName(p[1]), g.name or "?", U.ShortName(p[2]))
          end
        end
      end
    end
  end
end

function Alts:ScheduleAutoAccept()
  if self.acceptTimer then return end
  self.acceptTimer = MC:ScheduleTimer(function()
    self.acceptTimer = nil
    self:AutoAccept()
  end, 3 + math.random() * 5)
end

------------------------------------------------------------------------
function Alts:Prune()
  local now, me = MC:Now(), MC:Me()
  -- Forever: earlier versions saved characters as "First-" (without the last name).
  if MC:Realmless() then
    for _, t in ipairs({ DB().chars, DB().links, DB().peers }) do
      for name in pairs(t) do
        if U.ForeverName(name) ~= name then t[name] = nil end
      end
    end
  end
  for name, c in pairs(DB().chars) do
    if name ~= me and now - (c.last or 0) > FORGET_CHAR_AFTER then
      DB().chars[name] = nil
      DB().links[name] = nil
    end
  end
end

function Alts:Init()
  self:Record()
  self:Prune()
  self:UpdateMyClaim()
  MC:On("PLAYER_LEVEL_UP", function(level)
    local c = DB().chars[MC:Me()]
    if c then c.lv = tonumber(level) or UnitLevel("player") end
  end)
  MC:On("MC_GROUPS_CHANGED", function() self:ScheduleAutoAccept() end)
end

return Alts
