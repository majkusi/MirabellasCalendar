std = "lua51"
max_line_length = 140
exclude_files = { "MirabellasCalendar/Libs/**" }
ignore = {
  "212/self", -- unused self
  "212/_.*",  -- unused args named _...
}

files["tests/**"] = { std = "+busted" }

globals = { "MirabellasCalendar", "UISpecialFrames" }

read_globals = {
  -- Lua extensions in WoW
  "strtrim", "wipe", "tinsert", "date", "time", "hooksecurefunc", "geterrorhandler", "issecretvalue",
  -- Libraries
  "LibStub",
  -- Frames / UI
  "CreateFrame", "UIParent", "Minimap", "GameTooltip", "DEFAULT_CHAT_FRAME", "NUM_CHAT_WINDOWS",
  "GameFontNormalLarge", "RaidWarningFrame", "RaidNotice_AddMessage", "ChatTypeInfo",
  "ChatFrame_RemoveChannel", "ChatFrame_AddMessageEventFilter", "ChatFrameUtil",
  "MenuUtil", "EventRegistry", "PlaySound", "SOUNDKIT", "RAID_CLASS_COLORS", "C_ClassColor",
  "ERR_CHAT_PLAYER_NOT_FOUND_S", "GetCursorPosition", "IsShiftKeyDown", "InCombatLockdown", "GetTime", "FlashClientIcon",
  -- Player / realm / time
  "UnitName", "UnitClass", "UnitLevel", "GetRealmName", "GetNormalizedRealmName", "GetServerTime",
  "C_DateAndTime",
  -- Guild
  "IsInGuild", "GuildRoster", "GetGuildInfo", "GetUnitName", "GetNumGuildMembers", "GetGuildRosterInfo", "C_GuildInfo",
  "GuildControlGetNumRanks", "GuildControlGetRankName",
  -- Chat / channels / comms
  "C_ChatInfo", "Enum", "GetChannelName", "GetChannelList", "JoinTemporaryChannel", "LeaveChannelByName",
  -- Group
  "IsInGroup", "IsInRaid", "GetNumGroupMembers", "UnitIsGroupLeader", "UnitIsGroupAssistant",
  "UnitInParty", "UnitInRaid", "C_PartyInfo", "InviteUnit", "ConvertToRaid",
}
