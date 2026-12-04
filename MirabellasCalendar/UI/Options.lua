local ADDON, ns = ...
local MC, L = ns.MC, ns.L
local Options = {}
ns.Options = Options

-- Names are functions so the panel follows a language change immediately.
local function T(key) return function() return L[key] end end

local function toggle(order, key, name, desc)
  return {
    type = "toggle", order = order, width = "full", name = T(name), desc = desc and T(desc),
    get = function() return MC.db.profile.notify[key] end,
    set = function(_, v)
      MC.db.profile.notify[key] = v
      if key == "minimap" then ns.Notify:UpdateMinimap() end
      if key == "pulse" then ns.Notify:UpdateCounter() end
    end,
  }
end

local function buildOptions()
  return {
    type = "group",
    name = MC.TITLE,
    args = {
      language = {
        type = "select", order = 1, name = T("Language"),
        values = ns.LANGUAGES,
        get = function() return MC.db.profile.language end,
        set = function(_, v)
          MC.db.profile.language = v
          ns.UI.RequestRefresh()
          MC:Print(L["Language changed. Some texts update after /reload."])
        end,
      },
      timeMode = {
        type = "select", order = 2, name = T("Show times in"),
        values = function() return { realm = L["realm time"], ["local"] = L["local time"] } end,
        get = function() return MC.db.profile.timeMode end,
        set = function(_, v) MC.db.profile.timeMode = v; ns.UI.RequestRefresh() end,
      },
      notifyHeader = { type = "header", order = 10, name = T("Notifications") },
      chat = toggle(11, "chat", "Chat message about new events"),
      popup = toggle(12, "popup", "Popup with quick sign-up buttons"),
      minimap = toggle(13, "minimap", "Minimap button with counter"),
      pulse = toggle(13.1, "pulse", "Pulse the minimap button while there are new events"),
      flash = toggle(13.2, "flash", "Flash the taskbar icon on new events (game in background)"),
      sound = toggle(14, "sound", "Sound"),
      reminder = toggle(15, "reminder", "Reminder before events I signed up for"),
      reminderMin = {
        type = "range", order = 16, name = T("Remind me this many minutes before"),
        min = 1, max = 120, step = 1, width = "double",
        disabled = function() return not MC.db.profile.notify.reminder end,
        get = function() return MC.db.profile.reminderMin end,
        set = function(_, v) MC.db.profile.reminderMin = v end,
      },
      toolsHeader = { type = "header", order = 30, name = T("Tools") },
      sync = {
        type = "execute", order = 31, name = T("Sync now"),
        func = function() ns.Comm:SyncAll(true); MC:Print(L["Synchronizing..."]) end,
      },
      groups = {
        type = "execute", order = 32, name = T("Groups"),
        func = function() ns.UI.Groups:Open() end,
      },
    },
  }
end

function Options:Register()
  LibStub("AceConfig-3.0"):RegisterOptionsTable(ADDON, buildOptions)
  local dialog = LibStub("AceConfigDialog-3.0")
  dialog:SetDefaultSize(ADDON, 520, 480)
  dialog:AddToBlizOptions(ADDON, MC.TITLE)
end

function Options:Open()
  local dialog = LibStub("AceConfigDialog-3.0")
  dialog:Open(ADDON)
  local w = dialog.OpenFrames and dialog.OpenFrames[ADDON]
  if w then ns.UI.Opaque(w.frame) end
end
