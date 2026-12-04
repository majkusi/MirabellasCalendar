-- Localization. Keys are the English strings themselves, so English needs no
-- table: a missing translation falls back to the key. The language is chosen
-- in the addon settings (not from the game client locale).
local _, ns = ...

ns.locales = ns.locales or {}

ns.L = setmetatable({}, {
  __index = function(_, key)
    local lang = ns.db and ns.db.profile and ns.db.profile.language or "enUS"
    local t = ns.locales[lang]
    return (t and t[key]) or key
  end,
})

ns.LANGUAGES = { enUS = "English", plPL = "Polski" }
