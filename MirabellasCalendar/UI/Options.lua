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

local STATUS = {
  me = "|cff999999%s|r", ok = "|cff55ff55%s|r", login = "|cffffcc00%s|r", shareme = "|cffffcc00%s|r",
}
local STATUS_TEXT = {
  me = "this character", ok = "confirmed",
  login = "waiting: log in on this character once",
  shareme = "also tick the character you are playing",
}

local CHARS_HELP = "Ticked characters are shown to your groups as alts of each other, so you can sign up any of them "
      .. "from the character you are playing. Each ticked character has to log in once to confirm. "
      .. "Characters appear here after logging in with the addon."

-- "My characters": tick the characters to share as alts
local function addCharacters(args)
  args.charsHeader = { type = "header", order = 40, name = T("My characters") }
  args.charsDesc = {
    type = "description", order = 41, fontSize = "medium",
    name = T(CHARS_HELP),
  }
  for i, name in ipairs(ns.Alts:AccountChars()) do
    args["char" .. i] = {
      type = "toggle", order = 42 + i * 0.01, width = "full",
      name = function()
        local info = ns.Alts:Info(name) or {}
        local st = ns.Alts:Status(name)
        local s = ns.UI.ClassName(name, info.cl) .. (info.lv and ("  " .. info.lv) or "")
        if STATUS[st] then s = s .. "  -  " .. string.format(STATUS[st], L[STATUS_TEXT[st]]) end
        return s
      end,
      get = function() local info = ns.Alts:Info(name); return info and info.share == true end,
      set = function(_, v) ns.Alts:SetShared(name, v) end,
    }
  end
end

local function buildOptions()
  local opts = {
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
  if MC.db then addCharacters(opts.args) end
  return opts
end

function Options:Register()
  LibStub("AceConfig-3.0"):RegisterOptionsTable(ADDON, buildOptions)
  local dialog = LibStub("AceConfigDialog-3.0")
  dialog:SetDefaultSize(ADDON, 520, 480)
  dialog:AddToBlizOptions(ADDON, MC.TITLE)
  -- Alt confirmations can arrive while the window is open.
  MC:On("MC_DATA_CHANGED", function(what)
    if what == "alts" then LibStub("AceConfigRegistry-3.0"):NotifyChange(ADDON) end
  end)
end

function Options:Open()
  local dialog = LibStub("AceConfigDialog-3.0")
  dialog:Open(ADDON)
  local w = dialog.OpenFrames and dialog.OpenFrames[ADDON]
  if w then ns.UI.Opaque(w.frame) end
end
