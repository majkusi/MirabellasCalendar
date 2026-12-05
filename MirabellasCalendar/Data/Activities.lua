-- Activity presets for WoW: Forever (source: warcraft.wiki.gg/wiki/WoW_Forever, Dec 2026).
-- Sizes and role caps are only defaults; every field can be changed in the editor.
-- New content (2027 roadmap raids/dungeons): just append entries here.
local _, ns = ...
local A = {}
ns.Activities = A

local function caps(t, h, d) return { tank = t, heal = h, dps = d } end

local LIST = {
  -- Raids
  { id = "barrow",    cat = "raid", name = "Barrow Deeps",   size = 10, caps = caps(2, 2, 6) },
  { id = "hyjal",     cat = "raid", name = "Hyjal Summit",   size = 20, caps = caps(2, 5, 13) },
  { id = "onyxia",    cat = "raid", name = "Onyxia's Lair",  size = 40, caps = caps(4, 10, 26) },
  -- Battlegrounds
  { id = "wsg",       cat = "bg",   name = "Warsong Gulch",     size = 10, caps = caps(0, 0, 0) },
  { id = "ab",        cat = "bg",   name = "Arathi Basin",      size = 15, caps = caps(0, 0, 0) },
  { id = "darkspear", cat = "bg",   name = "Darkspear Islands", size = 15, caps = caps(0, 0, 0) },
  { id = "av",        cat = "bg",   name = "Alterac Valley",    size = 40, caps = caps(0, 0, 0) },
  -- PvP (selected automatically when the PvP type is chosen)
  { id = "pvp",       cat = "pvp",  name = "PvP event",      size = 10, caps = caps(0, 0, 0), default = true },
}

local DUNGEONS = {
  { "hallthanes", "Hall of Thanes", 13, 20 },
  { "rfc", "Ragefire Chasm", 13, 19 },
  { "lordaeron", "Ruins of Lordaeron", 15, 22 },
  { "wc", "Wailing Caverns", 15, 24 },
  { "dm", "Deadmines", 17, 26 },
  { "sfk", "Shadowfang Keep", 20, 30 },
  { "stocks", "Stormwind Stockades", 24, 32 },
  { "bfd", "Blackfathom Deeps", 24, 32 },
  { "excavation", "Excavation Site: Wetlands", 26, 33 },
  { "dalaran", "City of Dalaran", 28, 35 },
  { "rfk", "Razorfen Kraul", 29, 38 },
  { "gnomer", "Gnomeregan", 29, 38 },
  { "smgy", "Scarlet Monastery: Graveyard", 30, 38 },
  { "smlib", "Scarlet Monastery: Library", 33, 41 },
  { "drowned", "The Drowned City", 35, 42 },
  { "smarm", "Scarlet Monastery: Armory", 36, 44 },
  { "rfd", "Razorfen Downs", 37, 46 },
  { "smcath", "Scarlet Monastery: Cathedral", 38, 46 },
  { "kroldok", "Krol'dok Stronghold", 40, 47 },
  { "ulda", "Uldaman", 41, 51 },
  { "zf", "Zul'Farrak", 44, 54 },
  { "mara", "Maraudon", 46, 55 },
  { "alcaz", "Alcaz Prison", 48, 55 },
  { "st", "Sunken Temple", 50, 60 },
  { "brd", "Blackrock Depths", 52, 60 },
  { "warpwood", "Dire Maul: East", 54, 60 },
  { "lbrs", "Lower Blackrock Spire", 55, 60 },
  { "blackmaw", "Blackmaw Hold", 55, 60 },
  { "gardens", "Dire Maul: West", 56, 60 },
  { "gordok", "Dire Maul: North", 56, 60 },
  { "shaper", "Shaper's Terrace", 58, 60 },
  { "stratmain", "Stratholme: Main Gate", 58, 60 },
  { "stratservice", "Stratholme: Service Gate", 58, 60 },
  { "scholo", "Scholomance", 58, 60 },
  { "ubrs", "Upper Blackrock Spire", 59, 60, 10 },
}

-- Dungeons from this minimum level up are listed under "Endgame" in the editor.
A.ENDGAME_MIN_LEVEL = 50

for _, d in ipairs(DUNGEONS) do
  local size = d[5] or 5
  LIST[#LIST + 1] = {
    id = d[1], cat = "dungeon", name = d[2], minLevel = d[3], maxLevel = d[4],
    size = size, caps = size == 5 and caps(1, 1, 3) or caps(2, 2, 6),
    endgame = d[3] >= A.ENDGAME_MIN_LEVEL,
  }
end

local BY_ID = {}
for _, a in ipairs(LIST) do BY_ID[a.id] = a end

function A.Get(id) return id and BY_ID[id] end

-- Activities of one category split into sections, in display order:
-- { { title = "Endgame"|"Leveling"|nil, items = {...} }, ... }
-- Only dungeons are split; other categories return one untitled section.
function A.Sections(cat)
  local all = A.ForCategory(cat)
  if cat ~= "dungeon" then return { { items = all } } end
  local endgame, leveling = {}, {}
  for _, a in ipairs(all) do
    local t = a.endgame and endgame or leveling
    t[#t + 1] = a
  end
  return { { title = "Endgame", items = endgame }, { title = "Leveling", items = leveling } }
end

-- Activities of one category, in list order
function A.ForCategory(cat)
  local out = {}
  for _, a in ipairs(LIST) do if a.cat == cat then out[#out + 1] = a end end
  return out
end

-- The preset picked automatically when a category is chosen, if any
function A.Default(cat)
  for _, a in ipairs(LIST) do if a.cat == cat and a.default then return a end end
end

-- tr: optional translation function for the name
function A.Label(a, tr)
  local name = tr and tr(a.name) or a.name
  if a.minLevel then
    if a.size ~= 5 then return string.format("%s (%d-%d, %d)", name, a.minLevel, a.maxLevel, a.size) end
    return string.format("%s (%d-%d)", name, a.minLevel, a.maxLevel)
  end
  if a.size and a.size > 0 then return string.format("%s (%d)", name, a.size) end
  return name
end

return A
