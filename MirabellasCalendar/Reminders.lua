-- Reminds the player shortly before events they signed up for (Yes / Maybe).
local _, ns = ...
local MC = ns.MC
local Reminders = {}
ns.Reminders = Reminders

function Reminders:Check()
  local p = MC.db.profile
  if not p.notify.reminder then return end
  local me = MC:Me()
  local now = MC:Now()
  local lead = (p.reminderMin or 15) * 60
  local today = MC:Today()
  for _, o in ipairs(ns.Store:Occurrences(today - 1, today + 1)) do
    local who, entry = ns.Store:MyEntry(o.key)
    if entry and (entry.s == "yes" or entry.s == "maybe") and not MC.db.char.reminded[o.key] then
      local start = MC:OccStart(o.ev, o.day)
      if now >= start - lead and now < start + 300 then
        MC.db.char.reminded[o.key] = true
        ns.Notify:Reminder(o, math.max(0, math.floor((start - now) / 60 + 0.5)), who ~= me and who or nil)
      end
    end
  end
end

function Reminders:Init()
  MC:ScheduleRepeatingTimer(function() self:Check() end, 30)
end
