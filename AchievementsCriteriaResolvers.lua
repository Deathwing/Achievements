local Achievements = _G.Achievements;
if not Achievements then
	error("Achievements: Achievements.lua must load before AchievementsCriteriaResolvers.lua");
end

local Private = Achievements.private;
local API = {};
for _, name in ipairs({ "GetItemInfo", "GetItemInfoInstant", "GetSpellInfo", "UnitAura", "GetNumFactions", "GetFactionInfo", "GetFactionInfoByID", "ExpandFactionHeader", "CollapseFactionHeader", "GetQuestsCompleted", "GetNumSkillLines", "GetSkillLineInfo", "GetNumBankSlots", "GetNumRaidMembers", "GetNumPartyMembers", "UnitIsMounted" }) do
	API[name] = rawget(_G, name) or (rawget(_G, "AchievementsForeverCompat") or {})[name];
end
local data = Private.data;
local ACHIEVEMENT_DATA = data.achievements;
local CRITERIA_DATA = data.criteria;
local CRITERIA_TREE_DATA = data.criteriaTrees;
local CRITERIA_TREE_CHILDREN = data.criteriaTreeChildren;
local ACHIEVEMENT_BY_CRITERIA = data.achievementByCriteria or {};
local MODIFIER_TREE_DATA = data.modifierTrees or {};
local MODIFIER_TREE_CHILDREN = data.modifierTreeChildren or {};

-- Forward declarations for modifier-tree helpers used in early code paths.
local RecordCriteriaEvent;
local BuildKillCombatContext;
local GetPlayerRaceID;
local GetCurrentMapID;
local GetCurrentZoneAreaID;
local GetCreatureIDFromGUID;
local EvaluateCriteriaModifier;
local EvaluateModifierTreeNode;
local QUEST_AREA_QUESTS = data.questAreaQuests or {};
local QUEST_SORT_QUESTS = data.questSortQuests or {};
local UI_MAP_DATA = data.uiMaps or {};
local WORLD_MAP_OVERLAY_DATA = data.worldMapOverlays or {};
local SPELL_NAME_DATA = data.spellNames or {};
local SKILL_LINE_DATA = data.skillLines or {};
local SKILL_LINE_ABILITY_DATA = data.skillLineAbilities or {};
local FACTION_DATA = data.factions or {};
local ITEM_DATA = data.items or {};
local EMOTE_DATA = data.emotes or {};

local function AddDebugPart(parts, name, value)
	if value ~= nil then
		parts[#parts + 1] = name .. "=" .. tostring(value);
	end
end

local function FormatDebugContext(ctx)
	if type(ctx) ~= "table" then
		return "";
	end

	local parts = {};
	AddDebugPart(parts, "achievement", ctx.achievementID);
	AddDebugPart(parts, "criteria", ctx.criteriaID);
	AddDebugPart(parts, "type", ctx.criteriaType);
	AddDebugPart(parts, "asset", ctx.assetID);
	AddDebugPart(parts, "item", ctx.itemID);
	AddDebugPart(parts, "itemClass", ctx.itemClass);
	AddDebugPart(parts, "itemSubclass", ctx.itemSubclass);
	AddDebugPart(parts, "itemLevel", ctx.itemLevel);
	AddDebugPart(parts, "itemQuality", ctx.itemQuality);
	if #parts == 0 then
		return "";
	end
	return " (" .. table.concat(parts, ", ") .. ")";
end

local function DebugDataInvariant(onceKey, message)
	if Private.IsDebugBuild and Private.IsDebugBuild() and Private.DebugWarning then
		Private.DebugWarning(onceKey, message);
	end
end

local FACTION_ALLIANCE = 1;
local FACTION_HORDE = 0;

local CRITERIA_TREE_OPERATOR = {
	SINGLE = 0,
	SINGLE_NOT_COMPLETED = 1,
	ALL = 4,
	SUM_CHILDREN = 5,
	MAX_CHILD = 6,
	COUNT_DIRECT_CHILDREN = 7,
	ANY = 8,
	SUM_CHILDREN_WEIGHT = 9,
};

local CRITERIA_TREE_FLAGS = {
	PROGRESS_BAR = 0x1,
	DO_NOT_DISPLAY = 0x2,
	IS_DATE = 0x4,
	IS_MONEY = 0x8,
	TOAST_ON_COMPLETE = 0x10,
	USE_OBJECTS_DESCRIPTION = 0x20,
	SHOW_FACTION_SPECIFIC_CHILD = 0x40,
	DISPLAY_ALL_CHILDREN = 0x80,
	AWARD_BONUS_REP = 0x100,
	TREAT_AS_ALLIANCE = 0x200,
	TREAT_AS_HORDE = 0x400,
	DISPLAY_AS_FRACTION = 0x800,
	IS_FOR_QUEST = 0x1000,
};

local CRITERIA_FLAGS = {
	FAIL_ACHIEVEMENT = 0x1,
	RESET_ON_START = 0x2,
	SERVER_ONLY = 0x4,
	ALWAYS_SAVE_TO_DB = 0x8,
	ALLOW_DECREMENT = 0x10,
	IS_FOR_QUEST = 0x20,
};

local CRITERIA_START_EVENT = {
	NONE = 0,
	REACH_LEVEL = 1,
	COMPLETE_DAILY_QUEST = 2,
	START_BATTLEGROUND = 3,
	WIN_RANKED_ARENA_MATCH = 4,
	GAIN_AURA = 5,
	GAIN_AURA_EFFECT = 6,
	CAST_SPELL = 7,
	HAVE_SPELL_CAST_ON_YOU = 8,
	ACCEPT_QUEST = 9,
	KILL_NPC = 10,
	KILL_PLAYER = 11,
	USE_ITEM = 12,
	SEND_EVENT = 13,
	BEGIN_SCENARIO_STEP = 14,
};

local CRITERIA_FAIL_EVENT = {
	NONE = 0,
	DEATH = 1,
	DAILY_QUEST_STREAK_EXPIRED = 2,
	LEAVE_BATTLEGROUND = 3,
	LOSE_RANKED_ARENA_MATCH = 4,
	LOSE_AURA = 5,
	GAIN_AURA = 6,
	GAIN_AURA_EFFECT = 7,
	CAST_SPELL = 8,
	HAVE_SPELL_CAST_ON_YOU = 9,
	MODIFY_PARTY_STATUS = 10,
	LOSE_PET_BATTLE = 11,
	BATTLE_PET_DIES = 12,
	DAILY_QUESTS_CLEARED = 13,
	SEND_EVENT = 14,
};

local CRITERIA_TYPE = {
	KILL_NPC = 0,
	WIN_BATTLEGROUND = 1,
	COMPLETE_RESEARCH_PROJECT = 2,
	COMPLETE_ANY_RESEARCH_PROJECT = 3,
	FIND_RESEARCH_OBJECT = 4,
	REACH_LEVEL = CRITERIA_TYPE_REACH_LEVEL or 5,
	EXHAUST_RESEARCH_SITE = 6,
	SKILL_RAISED = 7,
	EARN_ACHIEVEMENT = CRITERIA_TYPE_ACHIEVEMENT or 8,
	QUESTS_COMPLETED = 9,
	COMPLETE_ANY_DAILY_QUEST_PER_DAY = 10,
	QUESTS_COMPLETED_IN_AREA = 11,
	CURRENCY_GAINED = 12,
	DAMAGE_DEALT = 13,
	DAILY_QUESTS_COMPLETED = 14,
	PARTICIPATE_IN_BATTLEGROUND = 15,
	DIE_ON_MAP = 16,
	DIE_ANYWHERE = 17,
	DIE_IN_INSTANCE_WITH_MAX_PLAYERS = 18,
	RUN_INSTANCE_WITH_MAX_PLAYERS = 19,
	GET_KILLED_BY_CREATURE = 20,
	DESIGNER_VALUE = 21,
	COMPLETE_ANY_CHALLENGE_MODE = 22,
	DIE_TO_PLAYER = 23,
	MAX_DISTANCE_FALLEN_WITHOUT_DYING = 24,
	EARN_CHALLENGE_MODE_MEDAL = 25,
	DIE_TO_ENVIRONMENTAL_DAMAGE = 26,
	COMPLETE_QUEST = 27,
	HAVE_SPELL_CAST_ON_YOU = 28,
	CAST_SPELL = 29,
	WORLD_STATE_UI_VALUE_MODIFIED = 30,
	KILL_PLAYER_IN_AREA = 31,
	WIN_ARENA = 32,
	PARTICIPATE_IN_ARENA = 33,
	LEARN_OR_KNOW_SPELL = 34,
	HONORABLE_KILL = 35,
	ACQUIRE_ITEM = 36,
	WIN_RANKED_ARENA_MATCH = 37,
	TEAM_ARENA_RATING = 38,
	PERSONAL_ARENA_RATING = 39,
	SKILL_STEP = 40,
	USE_ITEM = 41,
	LOOT_ITEM = 42,
	REVEAL_WORLD_MAP_OVERLAY = 43,
	DEPRECATED_PVP_TITLES = 44,
	BANK_SLOTS_PURCHASED = 45,
	REPUTATION_GAINED = 46,
	TOTAL_EXALTED_FACTIONS = 47,
	GOT_HAIRCUT = 48,
	EQUIP_ITEM_IN_SLOT = 49,
	NEED_ROLL = 50,
	GREED_ROLL = 51,
	KILLING_BLOW_TO_CLASS = 52,
	KILLING_BLOW_TO_RACE = 53,
	EMOTE = 54,
	HEALING_DONE = 55,
	KILLING_BLOW = 56,
	EQUIP_ITEM = 57,
	QUESTS_COMPLETED_IN_SORT = 58,
	SELL_ITEMS_TO_VENDORS = 59,
	MONEY_SPENT_ON_RESPECS = 60,
	TOTAL_RESPECS = 61,
	MONEY_EARNED_FROM_QUESTING = 62,
	MONEY_SPENT_ON_TAXIS = 63,
	KILL_SPAWN_REGION_UNITS = 64,
	MONEY_SPENT_AT_BARBER = 65,
	MONEY_SPENT_ON_POSTAGE = 66,
	MONEY_LOOTED_FROM_CREATURES = 67,
	USE_GAME_OBJECT = 68,
	GAIN_AURA = 69,
	KILL_PLAYER_NO_HONOR_CHECK = 70,
	COMPLETE_CHALLENGE_MODE_ON_MAP = 71,
	CATCH_FISH_IN_POOL = 72,
	PLAYER_TRIGGER_GAME_EVENT = 73,
	LOGIN = 74,
	LEARN_SPELL_FROM_SKILL_LINE = 75,
	WIN_DUEL = 76,
	LOSE_DUEL = 77,
	KILL_ANY_NPC = 78,
	CREATE_ITEMS_BY_CASTING_LIMITED = 79,
	MONEY_EARNED_FROM_AUCTIONS = 80,
	BATTLE_PET_ACHIEVEMENT_POINTS = 81,
	AUCTION_ITEMS_POSTED = 82,
	HIGHEST_AUCTION_BID = 83,
	AUCTIONS_WON = 84,
	HIGHEST_ITEM_SOLD_VALUE = 85,
	MOST_MONEY_OWNED = 86,
	TOTAL_REVERED_FACTIONS = 87,
	TOTAL_HONORED_FACTIONS = 88,
	TOTAL_FACTIONS_ENCOUNTERED = 89,
	LOOT_ANY_ITEM = 90,
	OBTAIN_ANY_ITEM = 91,
	ANYONE_TRIGGER_SCENARIO_EVENT = 92,
	ROLL_ANY_NEED = 93,
	ROLL_ANY_GREED = 94,
	RELEASED_SPIRIT = 95,
	ACCOUNT_KNOWS_PET = 96,
	DEFEAT_ENCOUNTER_WHILE_ELIGIBLE_FOR_LOOT = 97,
	HIGHEST_DAMAGE_IN_SINGLE_ABILITY = 101,
	MOST_DAMAGE_TAKEN_IN_SINGLE_HIT = 102,
	TOTAL_DAMAGE_TAKEN = 103,
	LARGEST_HEAL_CAST = 104,
	TOTAL_HEALING_RECEIVED = 105,
	LARGEST_HEAL_RECEIVED = 106,
	ABANDON_ANY_QUEST = 107,
	BUY_TAXI = 108,
	GET_LOOT_BY_ACQUISITION = 109,
	LAND_TARGETED_SPELL = 110,
	LEARN_TRADESKILL_SKILL_LINE = 112,
	HONORABLE_KILLS_LOGIN_COUNTER = 113,
	ACCEPT_SUMMON = 114,
	EARN_ACHIEVEMENT_POINTS = 115,
	DISENCHANT_ROLL = 116,
	ROLL_ANY_DISENCHANT = 117,
	COMPLETE_LFG_DUNGEON = 118,
	COMPLETE_LFG_DUNGEON_WITH_STRANGERS = 119,
	KICKED_IN_LFG_INITIATOR = 120,
	KICKED_IN_LFG_VOTER = 121,
	KICKED_IN_LFG_TARGET = 122,
	ABANDON_LFG_DUNGEON = 123,
	GUILD_REPAIR_AMOUNT_SPENT = 124,
	GUILD_ATTAINED_LEVEL = 125,
	CREATE_ITEMS_BY_CASTING = 126,
	FISH_IN_ANY_POOL = 127,
	GUILD_BANK_TABS_PURCHASED = 128,
	EARN_GUILD_ACHIEVEMENT_POINTS = 129,
	WIN_ANY_BATTLEGROUND = 130,
	PARTICIPATE_IN_ANY_BATTLEGROUND = 131,
	BATTLEGROUND_RATING = 132,
	GUILD_TABARD_CREATED = 133,
	GUILD_QUESTS_COMPLETED = 134,
	GUILD_HONORABLE_KILLS = 135,
	GUILD_KILL_ANY_NPC = 136,
	GROUPED_TANK_LEFT_LFG_EARLY = 137,
	COMPLETE_GUILD_CHALLENGE = 138,
	COMPLETE_ANY_GUILD_CHALLENGE = 139,
	MARKED_AFK_IN_BATTLEGROUND = 140,
	REMOVED_FOR_AFK_IN_BATTLEGROUND = 141,
	START_ANY_BATTLEGROUND_AFK_TRACKING = 142,
	COMPLETE_ANY_BATTLEGROUND_AFK_TRACKING = 143,
	MARKED_SOMEONE_AFK = 144,
	COMPLETE_LFR_DUNGEON = 145,
	ABANDON_LFR_DUNGEON = 146,
	KICKED_IN_LFR_INITIATOR = 147,
	KICKED_IN_LFR_VOTER = 148,
	KICKED_IN_LFR_TARGET = 149,
	GROUPED_TANK_LEFT_LFR_EARLY = 150,
	COMPLETE_SCENARIO = 151,
	COMPLETE_SCENARIO_BY_ID = 152,
	ENTER_AREA_TRIGGER = 153,
	LEAVE_AREA_TRIGGER = 154,
	ACCOUNT_LEARNED_NEW_PET = 155,
	ACCOUNT_UNIQUE_PETS_OWNED = 156,
	ACCOUNT_OBTAIN_PET_THROUGH_BATTLE = 157,
	WIN_PET_BATTLE = 158,
	LOSE_PET_BATTLE = 159,
	ACCOUNT_BATTLE_PET_REACHED_LEVEL = 160,
	PLAYER_OBTAIN_PET_THROUGH_BATTLE = 161,
	PLAYER_EARN_PET_LEVEL = 162,
	ENTER_MAP_AREA = 163,
	LEAVE_MAP_AREA = 164,
	DEFEAT_ENCOUNTER = 165,
	COMPLETE_ANY_QUEST = 203,
	EARN_LICENSE = 204,
	ENTER_TOP_LEVEL_MAP_AREA = 225,
	LEAVE_TOP_LEVEL_MAP_AREA = 226,
	TRACKING_QUEST_COMPLETED = 250,
	FACTION_RELATED = 251,
	GAIN_LEVELS = 253,
	COMPLETE_QUEST_COUNT_ON_ACCOUNT = 257,
	AREA_TABLE_RELATED = 258,
	QUEST_SORT_RELATED = 259,
	WARBAND_BANK_TAB_PURCHASED = 260,
	REACH_RENOWN_LEVEL = 261,
	LEARN_TAXI_NODE = 262,
};

local CRITERIA_TYPE_LABELS = {
	[0] = "Kill NPC",
	[1] = "Win battleground",
	[2] = "Complete research project",
	[3] = "Complete any research project",
	[4] = "Find research object",
	[5] = "Reach level",
	[6] = "Exhaust any research site",
	[7] = "Skill raised",
	[8] = "Earn achievement",
	[9] = "Count of complete quests",
	[10] = "Complete any daily quest per day",
	[11] = "Complete quests in area",
	[12] = "Currency gained",
	[13] = "Damage dealt",
	[14] = "Complete daily quest",
	[15] = "Participate in battleground",
	[16] = "Die on map",
	[17] = "Die anywhere",
	[18] = "Die in instance with max players",
	[19] = "Run instance with max players",
	[20] = "Get killed by creature",
	[21] = "Designer value",
	[22] = "Complete any challenge mode",
	[23] = "Die to player",
	[24] = "Maximum distance fallen without dying",
	[25] = "Earn challenge mode medal",
	[26] = "Die to environmental damage",
	[27] = "Complete quest",
	[28] = "Have spell cast on you",
	[29] = "Cast spell",
	[30] = "Tracked WorldStateUI value modified",
	[31] = "Kill someone in PVP in area",
	[32] = "Win arena",
	[33] = "Participate in arena",
	[34] = "Learn or know spell",
	[35] = "Earn an honorable kill",
	[36] = "Acquire item",
	[37] = "Win a ranked arena match",
	[38] = "Earn team arena rating",
	[39] = "Earn personal arena rating",
	[40] = "Achieve skill step",
	[41] = "Use item",
	[42] = "Loot item",
	[43] = "Reveal world map overlay",
	[44] = "Deprecated PVP titles",
	[45] = "Bank slots purchased",
	[46] = "Reputation gained with faction",
	[47] = "Total exalted factions",
	[48] = "Got a haircut",
	[49] = "Equip item in slot",
	[50] = "Roll need and get value",
	[51] = "Roll greed and get value",
	[52] = "Deliver killing blow to class",
	[53] = "Deliver killing blow to race",
	[54] = "Do emote",
	[55] = "Healing done",
	[56] = "Delivered killing blow",
	[57] = "Equip item",
	[58] = "Complete quests in quest sort",
	[59] = "Sell items to vendors",
	[60] = "Money spent on respecs",
	[61] = "Total respecs",
	[62] = "Money earned from questing",
	[63] = "Money spent on taxis",
	[64] = "Killed all units in spawn region",
	[65] = "Money spent at barber shop",
	[66] = "Money spent on postage",
	[67] = "Money looted from creatures",
	[68] = "Use game object",
	[69] = "Gain aura",
	[70] = "Kill player without honor check",
	[71] = "Complete challenge mode on map",
	[72] = "Catch fish in fishing hole",
	[73] = "Player triggers game event",
	[74] = "Login",
	[75] = "Learn spell from skill line",
	[76] = "Win duel",
	[77] = "Lose duel",
	[78] = "Kill any NPC",
	[79] = "Create items by casting spell with limit",
	[80] = "Money earned from auctions",
	[81] = "Battle pet achievement points earned",
	[82] = "Items posted at auction",
	[83] = "Highest auction bid",
	[84] = "Auctions won",
	[85] = "Highest coin value of item sold",
	[86] = "Most money owned",
	[87] = "Total revered factions",
	[88] = "Total honored factions",
	[89] = "Total factions encountered",
	[90] = "Loot any item",
	[91] = "Obtain any item",
	[92] = "Anyone triggers scenario game event",
	[93] = "Roll any number on need",
	[94] = "Roll any number on greed",
	[95] = "Released spirit",
	[96] = "Account knows pet",
	[97] = "Defeat encounter while eligible for loot",
	[101] = "Highest damage done in one ability",
	[102] = "Most damage taken in one hit",
	[103] = "Total damage taken",
	[104] = "Largest heal cast",
	[105] = "Total healing received",
	[106] = "Largest heal received",
	[107] = "Abandon any quest",
	[108] = "Buy a taxi",
	[109] = "Get loot by acquisition",
	[110] = "Land targeted spell",
	[112] = "Learn tradeskill skill line",
	[113] = "Honorable kills login counter",
	[114] = "Accept summon",
	[115] = "Earn achievement points",
	[116] = "Roll disenchant and get value",
	[117] = "Roll any number on disenchant",
	[118] = "Completed LFG dungeon",
	[119] = "Completed LFG dungeon with strangers",
	[120] = "Kicked in LFG dungeon as initiator",
	[121] = "Kicked in LFG dungeon as voter",
	[122] = "Kicked in LFG dungeon as target",
	[123] = "Abandoned LFG dungeon",
	[124] = "Guild repair amount spent",
	[125] = "Guild attained level",
	[126] = "Created items by casting spell",
	[127] = "Fish in any pool",
	[128] = "Guild bank tabs purchased",
	[129] = "Earn guild achievement points",
	[130] = "Win any battleground",
	[131] = "Participate in any battleground",
	[132] = "Earn battleground rating",
	[133] = "Guild tabard created",
	[134] = "Count of complete quests for guild",
	[135] = "Honorable kills for guild",
	[136] = "Kill any NPC for guild",
	[137] = "Grouped tank left early in LFG dungeon",
	[138] = "Complete guild challenge",
	[139] = "Complete any guild challenge",
	[140] = "Marked AFK in battleground",
	[141] = "Removed for being AFK in battleground",
	[142] = "Start any battleground AFK tracking",
	[143] = "Complete any battleground AFK tracking",
	[144] = "Marked someone for being AFK",
	[145] = "Completed LFR dungeon",
	[146] = "Abandoned LFR dungeon",
	[147] = "Kicked in LFR dungeon as initiator",
	[148] = "Kicked in LFR dungeon as voter",
	[149] = "Kicked in LFR dungeon as target",
	[150] = "Grouped tank left early in LFR dungeon",
	[151] = "Complete scenario",
	[152] = "Complete scenario by ID",
	[153] = "Enter area trigger",
	[154] = "Leave area trigger",
	[155] = "Account learned new pet",
	[156] = "Account unique pets owned",
	[157] = "Account obtain pet through battle",
	[158] = "Win pet battle",
	[159] = "Lose pet battle",
	[160] = "Account battle pet reached level",
	[161] = "Player obtain pet through battle",
	[162] = "Player actively earn pet level",
	[163] = "Enter map area",
	[164] = "Leave map area",
	[165] = "Defeat encounter",
	[166] = "Garrison building place any",
	[167] = "Garrison building place specific",
	[168] = "Garrison building activate any",
	[169] = "Garrison building activate specific",
	[170] = "Garrison upgrade tier",
	[171] = "Garrison mission start any follower type",
	[172] = "Garrison mission start specific",
	[173] = "Garrison mission succeed any follower type",
	[174] = "Garrison mission succeed specific",
	[175] = "Garrison follower recruit any",
	[176] = "Garrison follower recruit specific",
	[177] = "Garrison acquire",
	[178] = "Garrison blueprint learn any",
	[179] = "Garrison blueprint learn specific",
	[180] = "Garrison specialization learn any",
	[181] = "Garrison specialization learn specific",
	[182] = "Garrison shipment collected",
	[183] = "Garrison follower item level changed",
	[184] = "Garrison follower level changed",
	[185] = "Learn toy",
	[186] = "Learn any toy",
	[187] = "Garrison follower quality upgraded",
	[188] = "Learn heirloom",
	[189] = "Learn any heirloom",
	[190] = "Earn artifact XP",
	[191] = "Artifact power ranks purchased",
	[192] = "Learn transmog",
	[193] = "Learn any transmog",
	[194] = "Player honor level increase",
	[195] = "Player prestige level increase",
	[196] = "Actively level to level",
	[197] = "Garrison talent complete research any",
	[198] = "Garrison talent complete research specific",
	[199] = "Learn any transmog in slot",
	[200] = "Recruit any garrison troop",
	[201] = "Garrison talent start research any",
	[202] = "Garrison talent start research specific",
	[203] = "Complete any quest",
	[204] = "Earn license",
	[205] = "Account collect transmog set group",
	[206] = "Player paragon level increase with faction",
	[207] = "Player has earned honor",
	[208] = "Kill NPC scenario criteria",
	[209] = "Artifact power rank purchased",
	[210] = "Choose any relic talent",
	[211] = "Choose relic talent",
	[212] = "Earn expansion level",
	[213] = "Account honor level reached",
	[214] = "Earn artifact experience for Azerite item",
	[215] = "Azerite level reached",
	[216] = "Mythic plus completed",
	[217] = "Scenario group completed",
	[218] = "Complete any replay quest",
	[219] = "Buy items from vendors",
	[220] = "Sell items to vendors",
	[221] = "Reach max level",
	[222] = "Memorize spell",
	[223] = "Learn transmog illusion",
	[224] = "Learn any transmog illusion",
	[225] = "Enter top level map area",
	[226] = "Leave top level map area",
	[227] = "Socket garrison talent",
	[228] = "Socket any soulbind conduit",
	[229] = "Obtain any item with currency value",
	[230] = "Mythic plus rating attained",
	[231] = "Spent talent point",
	[234] = "Display season",
	[239] = "Mythic plus display season ended",
	[240] = "Participate in rated solo shuffle round",
	[243] = "Gain reputation amount with faction",
	[246] = "Crafting order type",
	[249] = "Perks program month complete",
	[250] = "Complete tracking quest",
	[251] = "Faction related",
	[253] = "Gain levels",
	[257] = "Complete quest count on account",
	[258] = "Area table related",
	[259] = "Quest sort related",
	[260] = "Warband bank tab purchased",
	[261] = "Reach renown level",
	[262] = "Learn taxi node",
};

local Resolvers = Achievements.criteriaResolvers or {};
Achievements.criteriaResolvers = Resolvers;
Resolvers.criteriaTypes = CRITERIA_TYPE;
Resolvers.criteriaTypeLabels = CRITERIA_TYPE_LABELS;
Resolvers.criteriaTreeOperators = CRITERIA_TREE_OPERATOR;
Resolvers.criteriaTreeFlags = CRITERIA_TREE_FLAGS;
Resolvers.criteriaFlags = CRITERIA_FLAGS;
Resolvers.criteriaStartEvents = CRITERIA_START_EVENT;
Resolvers.criteriaFailEvents = CRITERIA_FAIL_EVENT;
Resolvers.criteriaTypeHandlers = Resolvers.criteriaTypeHandlers or {};
Resolvers.criteriaTreeOperatorHandlers = Resolvers.criteriaTreeOperatorHandlers or {};
Resolvers.creatures = data.creatures or {};
Resolvers.questAreaQuests = QUEST_AREA_QUESTS;
Resolvers.questSortQuests = QUEST_SORT_QUESTS;
Resolvers.uiMaps = UI_MAP_DATA;
Resolvers.worldMapOverlays = WORLD_MAP_OVERLAY_DATA;
Resolvers.spellNames = SPELL_NAME_DATA;
Resolvers.skillLines = SKILL_LINE_DATA;
Resolvers.factions = FACTION_DATA;
Resolvers.items = ITEM_DATA;
Resolvers.emotes = EMOTE_DATA;

function Resolvers.GetEmptyCriteriaList()
	Resolvers.emptyCriteriaList = Resolvers.emptyCriteriaList or {};
	return Resolvers.emptyCriteriaList;
end

function Resolvers.GetRecordableCriteriaByType(criteriaType)
	criteriaType = tonumber(criteriaType);
	if not criteriaType then
		return Resolvers.GetEmptyCriteriaList();
	end

	if not Resolvers.recordableCriteriaByType then
		local cache = {};
		for _, criteria in pairs(CRITERIA_DATA) do
			if Resolvers.IsClientRecordableCriteria(criteria) then
				local currentType = tonumber(criteria.type);
				if currentType then
					cache[currentType] = cache[currentType] or {};
					tinsert(cache[currentType], criteria);
				end
			end
		end
		Resolvers.recordableCriteriaByType = cache;
	end

	return Resolvers.recordableCriteriaByType[criteriaType] or Resolvers.GetEmptyCriteriaList();
end

function Resolvers.GetPerCriteriaRecordableCriteriaByType(criteriaType)
	criteriaType = tonumber(criteriaType);
	if not criteriaType then
		return Resolvers.GetEmptyCriteriaList();
	end

	if not Resolvers.perCriteriaRecordableCriteriaByType then
		local cache = {};
		for _, criteria in pairs(CRITERIA_DATA) do
			if Resolvers.IsClientRecordableCriteria(criteria) and Resolvers.UsesPerCriteriaProgress(criteria) then
				local currentType = tonumber(criteria.type);
				if currentType then
					cache[currentType] = cache[currentType] or {};
					cache[currentType][#cache[currentType] + 1] = criteria;
				end
			end
		end
		Resolvers.perCriteriaRecordableCriteriaByType = cache;
	end

	return Resolvers.perCriteriaRecordableCriteriaByType[criteriaType] or Resolvers.GetEmptyCriteriaList();
end

function Resolvers.GetCriteriaByStartEvent(startEvent)
	startEvent = tonumber(startEvent);
	if not startEvent then
		return Resolvers.GetEmptyCriteriaList();
	end

	if not Resolvers.criteriaByStartEvent then
		local cache = {};
		for _, criteria in pairs(CRITERIA_DATA) do
			local currentEvent = tonumber(criteria.startEvent);
			if currentEvent then
				cache[currentEvent] = cache[currentEvent] or {};
				tinsert(cache[currentEvent], criteria);
			end
		end
		Resolvers.criteriaByStartEvent = cache;
	end

	return Resolvers.criteriaByStartEvent[startEvent] or Resolvers.GetEmptyCriteriaList();
end

function Resolvers.GetRecordableCriteriaByFailEvent(failEvent)
	failEvent = tonumber(failEvent);
	if not failEvent then
		return Resolvers.GetEmptyCriteriaList();
	end

	if not Resolvers.recordableCriteriaByFailEvent then
		local cache = {};
		for _, criteria in pairs(CRITERIA_DATA) do
			if Resolvers.IsClientRecordableCriteria(criteria) then
				local currentEvent = tonumber(criteria.failEvent);
				if currentEvent then
					cache[currentEvent] = cache[currentEvent] or {};
					tinsert(cache[currentEvent], criteria);
				end
			end
		end
		Resolvers.recordableCriteriaByFailEvent = cache;
	end

	return Resolvers.recordableCriteriaByFailEvent[failEvent] or Resolvers.GetEmptyCriteriaList();
end

function Resolvers.MarkCriteriaRefreshType(criteriaTypes, criteriaType)
	criteriaType = tonumber(criteriaType);
	if not criteriaType then
		return criteriaTypes;
	end
	criteriaTypes = criteriaTypes or {};
	criteriaTypes[criteriaType] = true;
	return criteriaTypes;
end

function Resolvers.ScheduleCriteriaTypesRefresh(criteriaTypes, showAlerts, delay, reason)
	if not criteriaTypes then
		return false;
	end
	if Achievements.ScheduleCriteriaTypeRefresh then
		Achievements.ScheduleCriteriaTypeRefresh(criteriaTypes, showAlerts, delay, reason);
		return true;
	end
	if Achievements.RefreshCriteriaAchievements then
		Achievements.RefreshCriteriaAchievements(showAlerts);
		return true;
	end
	return false;
end

function Resolvers.BuildPlayerAuraSnapshot(unit)
	local snapshot = { spellIDs = {}, names = {} };
	if not API.UnitAura then
		snapshot.incomplete = true;
		return snapshot;
	end
	unit = unit or "player";
	for filterIndex = 1, 2 do
		local filter = filterIndex == 1 and "HELPFUL" or "HARMFUL";
		for auraIndex = 1, 40 do
			local name, _, _, _, _, _, _, _, _, auraSpellID = API.UnitAura(unit, auraIndex, filter);
			local nameSecret = Private.IsSecret(name);
			if not nameSecret and not name then
				break;
			end
			if not nameSecret and type(name) == "string" and name ~= "" then
				snapshot.names[name] = true;
			end
			-- A full scan can miss a tracked buff beyond the last visible slot.
			if Private.IsSecret(auraSpellID) or auraIndex == 40 then
				snapshot.incomplete = true;
			end
			auraSpellID = not Private.IsSecret(auraSpellID) and tonumber(auraSpellID) or 0;
			if auraSpellID ~= 0 then
				snapshot.spellIDs[auraSpellID] = true;
			end
		end
	end
	return snapshot;
end

function Resolvers.GetAuraCriteriaCache()
	if Resolvers.auraCriteriaCache then
		return Resolvers.auraCriteriaCache;
	end

	local cache = { gains = {}, starts = {}, fails = {} };
	for _, criteria in pairs(CRITERIA_DATA) do
		if Resolvers.IsClientRecordableCriteria(criteria) then
			if criteria.type == CRITERIA_TYPE.GAIN_AURA and criteria.asset and criteria.asset ~= 0 then
				tinsert(cache.gains, criteria);
			end

			local startSpellID = criteria.startAsset ~= 0 and criteria.startAsset or criteria.asset;
			if startSpellID and startSpellID ~= 0 and (criteria.startEvent == CRITERIA_START_EVENT.GAIN_AURA or criteria.startEvent == CRITERIA_START_EVENT.GAIN_AURA_EFFECT) then
				tinsert(cache.starts, criteria);
			end

			local failSpellID = criteria.failAsset ~= 0 and criteria.failAsset or criteria.asset;
			if failSpellID and failSpellID ~= 0 and (criteria.failEvent == CRITERIA_FAIL_EVENT.GAIN_AURA or criteria.failEvent == CRITERIA_FAIL_EVENT.GAIN_AURA_EFFECT or criteria.failEvent == CRITERIA_FAIL_EVENT.LOSE_AURA) then
				tinsert(cache.fails, criteria);
			end
		end
	end

	Resolvers.auraCriteriaCache = cache;
	return cache;
end

function Resolvers.LocaleLower(value)
	value = tostring(value or "");
	local ok, lowered = pcall(strlower, value);
	if ok and type(lowered) == "string" then
		return lowered;
	end
	return string.lower(value);
end

function Resolvers.GetClientLocale()
	local ok, locale = pcall(GetLocale);
	if ok and type(locale) == "string" then
		return locale;
	end
	return "enUS";
end

function Resolvers.IsEnglishClientLocale()
	local locale = Resolvers.GetClientLocale();
	return locale == "enUS" or locale == "enGB";
end

-- Generated names/descriptions are overlaid with the player's display locale,
-- which can differ from the client locale. Text that gets matched against live
-- client API strings must always be read in the client locale.
function Resolvers.GetClientLocaleText(tableName, recordID, fieldName)
	if Achievements.GetClientLocaleText then
		return Achievements.GetClientLocaleText(tableName, recordID, fieldName);
	end
	local targetTable = data[tableName];
	local record = type(targetTable) == "table" and targetTable[recordID] or nil;
	local value = type(record) == "table" and record[fieldName] or nil;
	if type(value) == "string" and value ~= "" then
		return value;
	end
	return nil;
end

function Resolvers.AddTextToken(tokens, value)
	if type(tokens) ~= "table" or type(value) ~= "string" or value == "" then
		return;
	end
	tokens[Resolvers.LocaleLower(value)] = true;
end

function Resolvers.GetFactionTextTokens()
	if Resolvers.factionTextTokens then
		return Resolvers.factionTextTokens;
	end
	local tokens = { Alliance = {}, Horde = {} };
	Resolvers.AddTextToken(tokens.Alliance, rawget and rawget(_G, "FACTION_ALLIANCE") or nil);
	Resolvers.AddTextToken(tokens.Alliance, rawget and rawget(_G, "ALLIANCE") or nil);
	Resolvers.AddTextToken(tokens.Horde, rawget and rawget(_G, "FACTION_HORDE") or nil);
	Resolvers.AddTextToken(tokens.Horde, rawget and rawget(_G, "HORDE") or nil);
	for _, factionID in ipairs({ 469, 730, 890 }) do
		Resolvers.AddTextToken(tokens.Alliance, Resolvers.GetClientLocaleText("factions", factionID, "name"));
	end
	for _, factionID in ipairs({ 67, 729, 889 }) do
		Resolvers.AddTextToken(tokens.Horde, Resolvers.GetClientLocaleText("factions", factionID, "name"));
	end
	Resolvers.factionTextTokens = tokens;
	return tokens;
end

function Resolvers.TextContainsAnyToken(text, tokens)
	if type(text) ~= "string" or type(tokens) ~= "table" then
		return false;
	end
	for token in pairs(tokens) do
		if token ~= "" and string.find(text, token, 1, true) then
			return true;
		end
	end
	return false;
end

function Resolvers.GetFactionFromLocalizedText(text)
	local sourceText = Resolvers.LocaleLower(text);
	local tokens = Resolvers.GetFactionTextTokens();
	local hasAlliance = Resolvers.TextContainsAnyToken(sourceText, tokens.Alliance);
	local hasHorde = Resolvers.TextContainsAnyToken(sourceText, tokens.Horde);
	if hasAlliance and not hasHorde then
		return "Alliance";
	elseif hasHorde and not hasAlliance then
		return "Horde";
	end
	return nil;
end

function Resolvers.GetFactionFromStableAssetText(text)
	local sourceText = Resolvers.LocaleLower(text);
	-- Widget icons are named <owner>_icon_<flag>, e.g. horde_icon_alliance_flag.
	local owner = string.match(sourceText, "^%s*(%a+)_icon_");
	if owner == "alliance" then
		return "Alliance";
	elseif owner == "horde" then
		return "Horde";
	end
	if string.find(sourceText, "alliance", 1, true) or string.find(sourceText, "stormpike", 1, true) or string.find(sourceText, "silverwing", 1, true) then
		return "Alliance";
	elseif string.find(sourceText, "horde", 1, true) or string.find(sourceText, "frostwolf", 1, true) or string.find(sourceText, "warsong", 1, true) then
		return "Horde";
	end
	return nil;
end

function Resolvers.ExtractTextIntegers(text)
	local numbers = {};
	if type(text) ~= "string" then
		return numbers;
	end
	for value in string.gmatch(text, "%d+") do
		numbers[#numbers + 1] = tonumber(value);
	end
	return numbers;
end

function Resolvers.ParseResourceScoreText(text, maxBases)
	local numbers = Resolvers.ExtractTextIntegers(text);
	if #numbers < 2 then
		return nil, nil;
	end
	maxBases = tonumber(maxBases) or 5;
	for index = 1, #numbers - 1 do
		local bases = numbers[index];
		if bases and bases >= 0 and bases <= maxBases then
			return bases, numbers[index + 1];
		end
	end
	return nil, nil;
end

function Resolvers.EscapeLuaPattern(text)
	return (tostring(text or ""):gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1"));
end

function Resolvers.FormatStringToPattern(formatString)
	if type(formatString) ~= "string" or formatString == "" then
		return nil;
	end
	local pattern = Resolvers.EscapeLuaPattern(formatString);
	pattern = string.gsub(pattern, "%%%%%d+%%%$s", ".-");
	pattern = string.gsub(pattern, "%%%%%d+%%%$d", "%%d+");
	pattern = string.gsub(pattern, "%%%%s", ".-");
	pattern = string.gsub(pattern, "%%%%d", "%%d+");
	return "^" .. pattern .. "$";
end

local criteriaTypeHandlers = Resolvers.criteriaTypeHandlers;
local criteriaTreeOperatorHandlers = Resolvers.criteriaTreeOperatorHandlers;
local questAreaQuests = Resolvers.questAreaQuests;
local questSortQuests = Resolvers.questSortQuests;
local uiMaps = Resolvers.uiMaps;
local worldMapOverlays = Resolvers.worldMapOverlays;
local spellNames = Resolvers.spellNames;
local skillLines = Resolvers.skillLines;
local factions = Resolvers.factions;
local items = Resolvers.items;
local emotes = Resolvers.emotes;

-- TBC Nagrand Slam uses type 11 quest-area criteria for AreaTable ID 3518.
-- Once questAreaQuests[3518] is populated, this counts completed quest IDs in that area.

local completedQuestLookupCache;
local worldMapOverlaysByArtID;
local exploredWorldMapOverlayCache;
local knownSpellCache;
local skillLineCache;
local factionCountCache;
local itemCountCache;
local equippedItemCache;
Resolvers.genericRidingSkillLineID = 762;
Resolvers.companionPetSkillLineID = 778;
Resolvers.dualTalentSpecializationSpellID = 63624;
Resolvers.classicRidingSkillSpells = { 824, 825, 826, 828, 10861, 10906, 10907, 18995 };
Resolvers.classicRidingSkillNames = {
	["horse riding"] = true,
	["wolf riding"] = true,
	["tiger riding"] = true,
	["ram riding"] = true,
	["raptor riding"] = true,
	["kodo riding"] = true,
	["mechanostrider piloting"] = true,
	["undead horsemanship"] = true,
};

local function ClearCompletedQuestLookup()
	completedQuestLookupCache = nil;
	Resolvers.questCountCache = nil;
	Private.MarkCriteriaSourceChanged("quests");
end

local function ClearExploredWorldMapOverlayCache()
	exploredWorldMapOverlayCache = nil;
	Private.MarkCriteriaSourceChanged("exploration");
end

local function ClearCharacterScanCache(part)
	if part == nil or part == "spells" then
		knownSpellCache = nil;
		Private.MarkCriteriaSourceChanged("spells");
	end
	if part == nil or part == "skills" then
		skillLineCache = nil;
		Private.MarkCriteriaSourceChanged("skills");
	end
	if part == nil or part == "factions" then
		factionCountCache = nil;
		Private.MarkCriteriaSourceChanged("factions");
	end
	if part == nil or part == "items" then
		itemCountCache = nil;
		equippedItemCache = nil;
		Resolvers.equippedItemCounts = nil;
		Private.MarkCriteriaSourceChanged("items");
	end
end

local function GetWorldMapOverlaysByArtID()
	if worldMapOverlaysByArtID then
		return worldMapOverlaysByArtID;
	end

	worldMapOverlaysByArtID = {};
	for overlayID, overlay in pairs(worldMapOverlays) do
		local uiMapArtID = overlay.uiMapArtID;
		if uiMapArtID and uiMapArtID ~= 0 then
			worldMapOverlaysByArtID[uiMapArtID] = worldMapOverlaysByArtID[uiMapArtID] or {};
			tinsert(worldMapOverlaysByArtID[uiMapArtID], overlay);
		end
	end

	return worldMapOverlaysByArtID;
end

local function ExploredTextureMatchesOverlay(texture, overlay)
	-- Forever shows Lake Elune'ara before discovery. Use native exploration credit for it.
	if Achievements.IS_FOREVER and overlay.id == 701 then
		return false;
	end
	if texture.textureWidth ~= overlay.textureWidth or texture.textureHeight ~= overlay.textureHeight
		or texture.offsetX ~= overlay.offsetX or texture.offsetY ~= overlay.offsetY then
		return false;
	end
	local hitRect = texture.hitRect;
	if not hitRect then
		return Achievements.IS_FOREVER and overlay.hitRectTop == 0 and overlay.hitRectBottom == 0
			and overlay.hitRectLeft == 0 and overlay.hitRectRight == 0;
	end

	return not Private.IsSecret(hitRect.top) and not Private.IsSecret(hitRect.bottom)
		and not Private.IsSecret(hitRect.left) and not Private.IsSecret(hitRect.right)
		and hitRect.top == overlay.hitRectTop and hitRect.bottom == overlay.hitRectBottom
		and hitRect.left == overlay.hitRectLeft and hitRect.right == overlay.hitRectRight;
end

function Resolvers.MergeExploredOverlaysForMap(exploredOverlays, uiMapID, overlaysByArtID)
	local uiMapArtID = C_Map.GetMapArtID(uiMapID);
	local overlays = not Private.IsSecret(uiMapArtID) and uiMapArtID and overlaysByArtID[uiMapArtID];
	if not overlays then
		return false;
	end

	local exploredTextures = C_MapExplorationInfo.GetExploredMapTextures(uiMapID);
	if Private.IsSecret(exploredTextures) or not exploredTextures then
		return false;
	end

	local discovered = false;
	for _, texture in ipairs(exploredTextures) do
		if not Private.IsSecret(texture) and not Private.IsSecret(texture.textureWidth)
			and not Private.IsSecret(texture.textureHeight) and not Private.IsSecret(texture.offsetX)
			and not Private.IsSecret(texture.offsetY) and not Private.IsSecret(texture.hitRect) then
			for _, overlay in ipairs(overlays) do
				if not exploredOverlays[overlay.id] and ExploredTextureMatchesOverlay(texture, overlay) then
					exploredOverlays[overlay.id] = true;
					discovered = true;
				end
			end
		end
	end

	return discovered;
end

local function BuildExploredWorldMapOverlayCache()
	local overlaysByArtID = GetWorldMapOverlaysByArtID();
	local exploredOverlays = {};
	for uiMapID in pairs(uiMaps) do
		Resolvers.MergeExploredOverlaysForMap(exploredOverlays, uiMapID, overlaysByArtID);
	end

	if Resolvers.MergeNativeExploration then
		for achievementID in pairs(data.criteriaByAchievement) do
			Resolvers.MergeNativeExploration(exploredOverlays, achievementID);
		end
	end
	return exploredOverlays;
end

function Resolvers.UpdateNativeExploration(achievementID)
	if exploredWorldMapOverlayCache and Resolvers.MergeNativeExploration and Resolvers.MergeNativeExploration(exploredWorldMapOverlayCache, achievementID) then
		Private.MarkCriteriaSourceChanged("exploration");
		return true;
	end
	return false;
end

-- Incremental update used on MAP_EXPLORATION_UPDATED. Instead of throwing away
-- the whole cache and re-scanning every uiMap in the game (an expensive sweep of
-- C_Map.GetMapArtID / C_MapExplorationInfo.GetExploredMapTextures that caused
-- subzone-change stutter), only re-scan the player's current map and merge any
-- newly revealed overlays. Returns true when a new overlay was discovered, so
-- callers can skip a criteria refresh when nothing actually changed.
function Resolvers.UpdateExploredWorldMapOverlaysForCurrentMap()
	-- If the full cache was never built yet, leave it for the next
	-- IsWorldMapOverlayExplored() to populate fully and report no change.
	if not exploredWorldMapOverlayCache then
		return false;
	end

	local uiMapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player");
	if Private.IsSecret(uiMapID) or not uiMapID then
		return false;
	end

	local overlaysByArtID = GetWorldMapOverlaysByArtID();
	if Resolvers.MergeExploredOverlaysForMap(exploredWorldMapOverlayCache, uiMapID, overlaysByArtID) then
		Private.MarkCriteriaSourceChanged("exploration");
		return true;
	end
	return false;
end

local function IsWorldMapOverlayExplored(overlayID)
	if not worldMapOverlays[overlayID] then
		return nil;
	end

	if not exploredWorldMapOverlayCache then
		exploredWorldMapOverlayCache = BuildExploredWorldMapOverlayCache();
	end

	if not exploredWorldMapOverlayCache then
		return nil;
	end

	return exploredWorldMapOverlayCache[overlayID] == true;
end

local function IsKnownSpell(spellID)
	if not spellID or spellID == 0 then
		return nil;
	end

	knownSpellCache = knownSpellCache or {};
	if knownSpellCache[spellID] ~= nil then
		return knownSpellCache[spellID];
	end

	local known = IsSpellKnown(spellID, false) == true;
	if not known and IsPlayerSpell then
		known = IsPlayerSpell(spellID) == true;
	end
	if not known then
		local spellBank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player or nil;
		local ok, result;
		if spellBank then
			ok, result = pcall(C_SpellBook.IsSpellKnown, spellID, spellBank);
		else
			ok, result = pcall(C_SpellBook.IsSpellKnown, spellID);
		end
		known = ok and result == true;
	end

	knownSpellCache[spellID] = known == true;
	return knownSpellCache[spellID];
end

local function BuildSkillLineCache()
	local byName = {};
	for skillLineID in pairs(skillLines) do
		local skillLineName = Resolvers.GetClientLocaleText("skillLines", skillLineID, "name");
		if skillLineName then
			byName[string.lower(skillLineName)] = skillLineID;
		end
	end

	local cache = {};
	if Achievements.IS_FOREVER and C_SkillInfo and C_SkillInfo.GetSkillLineInfoByID then
		for skillLineID in pairs(skillLines) do
			local ok, info = pcall(C_SkillInfo.GetSkillLineInfoByID, skillLineID);
			if ok and type(info) == "table" and not info.isHeader and ((info.rank or 0) > 0 or (info.maxRank or 0) > 0) then
				cache[skillLineID] = {
					rank = (info.rank or 0) + (info.modifier or 0),
					maxRank = info.maxRank or 0,
				};
			end
		end
	end
	for skillIndex = 1, API.GetNumSkillLines() do
		local skillName, isHeader, _, skillRank, _, skillModifier, skillMaxRank = API.GetSkillLineInfo(skillIndex);
		if skillName and not isHeader then
			local normalizedSkillName = string.lower(skillName);
			local skillLineID = byName[normalizedSkillName];
			if not skillLineID and Resolvers.classicRidingSkillNames[normalizedSkillName] then
				skillLineID = Resolvers.genericRidingSkillLineID;
			end
			if skillLineID then
				local rank = (skillRank or 0) + (skillModifier or 0);
				local maxRank = skillMaxRank or 0;
				local existing = cache[skillLineID];
				if existing then
					existing.rank = math.max(existing.rank or 0, rank);
					existing.maxRank = math.max(existing.maxRank or 0, maxRank);
				else
					cache[skillLineID] = {
						rank = rank,
						maxRank = maxRank,
					};
				end
			end
		end
	end

	return cache;
end

local function GetSkillLineState(skillLineID)
	if not skillLines[skillLineID] then
		return nil;
	end

	if not skillLineCache then
		skillLineCache = BuildSkillLineCache();
	end

	if not skillLineCache then
		return nil;
	end

	return skillLineCache[skillLineID] or { rank = 0, maxRank = 0 };
end

local function GetSkillLineStep(skillLineState)
	local maxRank = skillLineState and skillLineState.maxRank or 0;
	if maxRank <= 0 then
		return 0;
	end

	return math.floor(maxRank / 75);
end

local function GetFactionStateByID(factionID)
	if not factionID or factionID == 0 then
		return nil;
	end

	local name, _, standingID, barMin, barMax, barValue = API.GetFactionInfoByID(factionID);
	if not name then
		return nil;
	end

	return {
		name = name,
		standingID = standingID or 0,
		barMin = barMin or 0,
		barMax = barMax or 0,
		barValue = barValue or 0,
	};
end

-- Each header toggle fires UPDATE_FACTION; the bootstrap ignores that many within a second so the scan does not retrigger itself.
function Resolvers.NoteFactionHeaderToggle()
	local now = GetTime();
	if now >= (Resolvers.factionScanUntil or 0) then
		Resolvers.factionScanEvents = 0;
	end
	Resolvers.factionScanEvents = (Resolvers.factionScanEvents or 0) + 1;
	Resolvers.factionScanUntil = now + 1;
end

function Resolvers.ConsumeFactionScanEvent()
	if (Resolvers.factionScanEvents or 0) > 0 and GetTime() < (Resolvers.factionScanUntil or 0) then
		Resolvers.factionScanEvents = Resolvers.factionScanEvents - 1;
		return true;
	end
	return false;
end

local function RestoreCollapsedFactionHeaders(collapsedHeaders)
	for factionIndex = API.GetNumFactions(), 1, -1 do
		local name, _, _, _, _, _, _, _, isHeader, isCollapsed = API.GetFactionInfo(factionIndex);
		if name and isHeader and not isCollapsed and collapsedHeaders[name] then
			Resolvers.NoteFactionHeaderToggle();
			API.CollapseFactionHeader(factionIndex);
		end
	end
end

function Resolvers.CountFactionStanding(counts, standingID)
	if not standingID or standingID <= 0 then
		return;
	end
	counts.encountered = counts.encountered + 1;
	if standingID >= 6 then
		counts.honored = counts.honored + 1;
	end
	if standingID >= 7 then
		counts.revered = counts.revered + 1;
	end
	if standingID >= 8 then
		counts.exalted = counts.exalted + 1;
	end
end

function Resolvers.CountVisibleFactions(counts, seen)
	local hasCollapsed, complete = false, true;
	for factionIndex = 1, API.GetNumFactions() do
		local name, _, standingID, _, _, _, _, _, isHeader, isCollapsed, hasRep, _, _, factionID = API.GetFactionInfo(factionIndex);
		if not name then
			complete = false;
		else
			if isHeader and isCollapsed then
				hasCollapsed = true;
			end
			if not isHeader or hasRep then
				if factionID then
					seen[factionID] = true;
				else
					complete = false;
				end
				Resolvers.CountFactionStanding(counts, standingID);
			end
		end
	end
	return hasCollapsed, complete;
end

-- Each header toggle costs about 20 ms in the client, so between full scans collapsed factions are read by the IDs the last full scan saw.
local function BuildFactionCountCache()
	local counts = { honored = 0, revered = 0, exalted = 0, encountered = 0 };
	local seen = {};
	local hasCollapsed, complete = Resolvers.CountVisibleFactions(counts, seen);
	local now = GetTime();
	if not hasCollapsed then
		if complete and next(seen) then
			Resolvers.knownFactionIDs = seen;
			Resolvers.knownFactionIDsAt = now;
		end
		return counts;
	end

	local known = Resolvers.knownFactionIDs;
	if complete and known and now - (Resolvers.knownFactionIDsAt or 0) < 300 then
		for factionID in pairs(known) do
			if not seen[factionID] then
				local name, _, standingID, _, _, _, _, _, isHeader, _, hasRep = API.GetFactionInfoByID(factionID);
				if name and (not isHeader or hasRep) then
					Resolvers.CountFactionStanding(counts, standingID);
				end
			end
		end
		for factionID in pairs(seen) do
			known[factionID] = true;
		end
		return counts;
	end

	local collapsedHeaders = {};
	local factionIndex = 1;
	while factionIndex <= API.GetNumFactions() do
		local name, _, _, _, _, _, _, _, isHeader, isCollapsed = API.GetFactionInfo(factionIndex);
		if name and isHeader and isCollapsed then
			collapsedHeaders[name] = true;
			Resolvers.NoteFactionHeaderToggle();
			API.ExpandFactionHeader(factionIndex);
		end
		factionIndex = factionIndex + 1;
	end

	counts = { honored = 0, revered = 0, exalted = 0, encountered = 0 };
	seen = {};
	local stillCollapsed, fullComplete = Resolvers.CountVisibleFactions(counts, seen);
	RestoreCollapsedFactionHeaders(collapsedHeaders);
	if fullComplete and not stillCollapsed and next(seen) then
		Resolvers.knownFactionIDs = seen;
		Resolvers.knownFactionIDsAt = now;
	end
	return counts;
end

local function GetFactionCounts()
	if not factionCountCache then
		factionCountCache = BuildFactionCountCache();
	end

	return factionCountCache;
end

local function GetContainerItemIDCompat(bagID, slotID)
	return C_Container.GetContainerItemID(bagID, slotID);
end

local function GetContainerItemCountCompat(bagID, slotID)
	local itemInfo, itemCount = C_Container.GetContainerItemInfo(bagID, slotID);
	if Private.IsSecret(itemInfo) then return nil; end
	if type(itemInfo) == "table" then
		itemCount = itemInfo.stackCount;
		if Private.IsSecret(itemCount) then return nil; end
		if itemCount == nil then itemCount = itemInfo.quantity; end
	end
	if not Private.IsSecret(itemCount) and type(itemCount) == "number" then return itemCount; end
end

local function CountEquippedItemID(itemID)
	local equippedCounts = Resolvers.equippedItemCounts;
	if not equippedCounts then
		equippedCounts = {};
		for inventorySlotID = 1, 19 do
			local equippedItemID = GetInventoryItemID("player", inventorySlotID);
			if Private.IsSecret(equippedItemID) then
				equippedCounts.incomplete = true;
			elseif equippedItemID then
				equippedCounts[equippedItemID] = (equippedCounts[equippedItemID] or 0) + 1;
			end
		end
		Resolvers.equippedItemCounts = equippedCounts;
	end

	return equippedCounts[itemID] or 0, equippedCounts.incomplete;
end

local function CountBagItemID(itemID)
	local bagCount = 0;
	local maxBagID = NUM_BAG_SLOTS or 4;
	for bagID = 0, maxBagID do
		local slots = C_Container.GetContainerNumSlots(bagID);
		if Private.IsSecret(slots) or type(slots) ~= "number" then return nil; end
		for slotID = 1, slots do
			local id = GetContainerItemIDCompat(bagID, slotID);
			if Private.IsSecret(id) then return nil; end
			if id == itemID then
				local count = GetContainerItemCountCompat(bagID, slotID);
				if not count then return nil; end
				bagCount = bagCount + count;
			end
		end
	end

	return bagCount;
end

local function GetOwnedItemCount(itemID)
	if not itemID or itemID == 0 then
		return nil;
	end

	itemCountCache = itemCountCache or {};
	if itemCountCache[itemID] ~= nil then
		return itemCountCache[itemID];
	end

	local quantity;
	local ok, result = pcall(C_Item.GetItemCount, itemID, true, false);
	if ok and Private.IsSecret(result) then
		Resolvers.evaluationVolatile = true;
		return nil;
	end
	if ok then
		quantity = result;
	end

	local equippedCount, hiddenSlot = CountEquippedItemID(itemID);
	if quantity == nil then
		local bagCount = not hiddenSlot and CountBagItemID(itemID) or nil;
		if bagCount == nil then
			Resolvers.evaluationVolatile = true;
			return nil;
		end
		quantity = bagCount + equippedCount;
	elseif equippedCount > 0 then
		quantity = math.max(quantity, equippedCount);
	end

	itemCountCache[itemID] = quantity or 0;
	return itemCountCache[itemID];
end

function Resolvers.GetCompanionPetItemIDs()
	if Resolvers.companionPetItemIDs then
		return Resolvers.companionPetItemIDs;
	end

	Resolvers.companionPetItemIDs = {};
	for itemID, item in pairs(items) do
		if item.class == 15 and item.subclass == 2 then
			tinsert(Resolvers.companionPetItemIDs, itemID);
		end
	end

	return Resolvers.companionPetItemIDs;
end

function Resolvers.CountOwnedCompanionPetItems()
	local owned = 0;
	for _, itemID in ipairs(Resolvers.GetCompanionPetItemIDs()) do
		local itemCount = GetOwnedItemCount(itemID);
		if itemCount and itemCount > 0 then
			owned = owned + 1;
		end
	end
	return owned;
end

local function GetEquippedItemCount(itemID)
	if not itemID or itemID == 0 then
		return nil;
	end

	equippedItemCache = equippedItemCache or {};
	if equippedItemCache[itemID] ~= nil then
		return equippedItemCache[itemID];
	end

	equippedItemCache[itemID] = CountEquippedItemID(itemID);
	return equippedItemCache[itemID];
end

local function HasFlag(flags, flag)
	flags = flags or 0;
	return bit.band(flags, flag) == flag;
end

function Resolvers.HasCriteriaFlag(criteria, flag)
	return criteria and HasFlag(criteria.flags or 0, flag) or false;
end

function Resolvers.HasCriteriaTreeFlag(criteriaTree, flag)
	return criteriaTree and HasFlag(criteriaTree.flags or 0, flag) or false;
end

function Resolvers.IsClientRecordableCriteria(criteria)
	return criteria and not Resolvers.HasCriteriaFlag(criteria, CRITERIA_FLAGS.SERVER_ONLY);
end

Resolvers.eventOnlyCriteriaTypes = {
	[CRITERIA_TYPE.GET_KILLED_BY_CREATURE] = true,
	[CRITERIA_TYPE.WORLD_STATE_UI_VALUE_MODIFIED] = true,
	[CRITERIA_TYPE.KILL_PLAYER_IN_AREA] = true,
	[CRITERIA_TYPE.HONORABLE_KILL] = true,
	[CRITERIA_TYPE.EQUIP_ITEM_IN_SLOT] = true,
	[CRITERIA_TYPE.KILLING_BLOW_TO_CLASS] = true,
	[CRITERIA_TYPE.KILLING_BLOW_TO_RACE] = true,
	[CRITERIA_TYPE.KILLING_BLOW] = true,
	[CRITERIA_TYPE.KILL_PLAYER_NO_HONOR_CHECK] = true,
	[CRITERIA_TYPE.KILL_ANY_NPC] = true,
	[CRITERIA_TYPE.LAND_TARGETED_SPELL] = true,
};

function Resolvers.IsEventOnlyCriteriaType(criteriaType)
	return Resolvers.eventOnlyCriteriaTypes[criteriaType] == true;
end

Resolvers.perCriteriaProgressCache = setmetatable({}, { __mode = "k" });

function Resolvers.UsesPerCriteriaProgress(criteria)
	if not criteria then
		return criteria;
	end
	local cache = Resolvers.perCriteriaProgressCache;
	local uses = cache[criteria];
	if uses == nil then
		uses = ((criteria.modifierTree and criteria.modifierTree ~= 0) or (criteria.startEvent and criteria.startEvent ~= CRITERIA_START_EVENT.NONE) or Resolvers.IsEventOnlyCriteriaType(criteria.type)) and true or false;
		cache[criteria] = uses;
	end
	return uses;
end

local function GetPlayerFaction()
	local factionGroup = UnitFactionGroup("player");
	if factionGroup == "Alliance" then
		return FACTION_ALLIANCE;
	elseif factionGroup == "Horde" then
		return FACTION_HORDE;
	end

	return nil;
end

Resolvers.treeFactionRequirement = {};

local function CriteriaTreeAppliesToPlayer(criteriaTree)
	if not criteriaTree then
		return true;
	end
	local requirements = Resolvers.treeFactionRequirement;
	local required = requirements[criteriaTree];
	if required == nil then
		if Resolvers.HasCriteriaTreeFlag(criteriaTree, CRITERIA_TREE_FLAGS.TREAT_AS_ALLIANCE) then
			required = FACTION_ALLIANCE;
		elseif Resolvers.HasCriteriaTreeFlag(criteriaTree, CRITERIA_TREE_FLAGS.TREAT_AS_HORDE) then
			required = FACTION_HORDE;
		else
			required = false;
		end
		requirements[criteriaTree] = required;
	end
	if required == false then
		return true;
	end
	return GetPlayerFaction() == required;
end

-- FACTION_ALLIANCE or FACTION_HORDE when only that faction's achievements use the criteria.
function Resolvers.GetCriteriaFaction(criteriaID)
	if not Resolvers.criteriaFactions then
		local factions = {};
		for achievementID, criteriaTreeIDs in pairs(data.criteriaByAchievement) do
			local achievement = ACHIEVEMENT_DATA[achievementID];
			local faction = achievement and tonumber(achievement.faction) or -1;
			for _, criteriaTreeID in ipairs(criteriaTreeIDs) do
				local id = CRITERIA_TREE_DATA[criteriaTreeID] and tonumber(CRITERIA_TREE_DATA[criteriaTreeID].criteriaID);
				if id and id ~= 0 then
					factions[id] = (factions[id] == nil or factions[id] == faction) and faction or -1;
				end
			end
		end
		Resolvers.criteriaFactions = factions;
	end
	local faction = Resolvers.criteriaFactions[tonumber(criteriaID)];
	return (faction == FACTION_ALLIANCE or faction == FACTION_HORDE) and faction or nil;
end

function Resolvers.CriteriaFactionAllowsProgress(criteriaID)
	local faction = Resolvers.GetCriteriaFaction(criteriaID);
	return faction == nil or faction == GetPlayerFaction();
end

-- Only the first faction change can find progress recorded for the other faction (before 1.2.2); it is set aside once.
function Resolvers.CheckFactionChange()
	local db = rawget(_G, "AchievementsCharacterDB");
	if type(db) ~= "table" or Resolvers.factionCheckedDB == db then
		return;
	end
	local faction = GetPlayerFaction();
	if faction == nil then
		return;
	end
	Resolvers.factionCheckedDB = db;
	local previous = db.criteriaFaction;
	db.criteriaFaction = faction;
	if previous == nil or previous == faction or db.criteriaBeforeFactionChange ~= nil or type(db.criteria) ~= "table" then
		return;
	end
	db.criteriaBeforeFactionChange = {};
	for criteriaID, record in pairs(db.criteria) do
		local achievementID = ACHIEVEMENT_BY_CRITERIA[criteriaID];
		local completed = achievementID and Private.IsSavedCompletionComplete(Private.GetSavedCompletions(achievementID)[achievementID]);
		if Resolvers.GetCriteriaFaction(criteriaID) == faction and not completed then
			db.criteriaBeforeFactionChange[criteriaID] = record;
			db.criteria[criteriaID] = nil;
		end
	end
	Private.MarkCriteriaTypeChanged(nil);
end

function Resolvers.IsAccountWideAchievement(achievementID)
	if type(Private.IsAccountWideAchievement) == "function" then
		return Private.IsAccountWideAchievement(achievementID) == true;
	end

	local achievement = achievementID and ACHIEVEMENT_DATA[achievementID];
	local flags = achievement and achievement.flags or 0;
	local accountWideFlag = 0x20000;
	return bit.band(flags, accountWideFlag) == accountWideFlag;
end

Resolvers.criteriaAccountProgressCache = {};

function Resolvers.CriteriaUsesAccountProgress(criteriaOrID)
	local criteriaID = type(criteriaOrID) == "table" and criteriaOrID.id or tonumber(criteriaOrID);
	if criteriaID == nil then
		return Resolvers.IsAccountWideAchievement(nil);
	end
	local cache = Resolvers.criteriaAccountProgressCache;
	local accountWide = cache[criteriaID];
	if accountWide == nil then
		accountWide = Resolvers.IsAccountWideAchievement(ACHIEVEMENT_BY_CRITERIA[criteriaID]);
		cache[criteriaID] = accountWide;
	end
	return accountWide;
end

Resolvers.criteriaAssetAccountProgressCache = Resolvers.criteriaAssetAccountProgressCache or {};

function Resolvers.CriteriaAssetUsesAccountProgress(criteriaType, assetID)
	criteriaType = tonumber(criteriaType);
	assetID = tonumber(assetID) or 0;
	if not criteriaType then
		return false;
	end

	local cache = Resolvers.criteriaAssetAccountProgressCache;
	local cacheKey = tostring(criteriaType) .. ":" .. tostring(assetID);
	if cache[cacheKey] ~= nil then
		return cache[cacheKey];
	end

	local matched = false;
	local accountOnly = true;
	for _, criteria in pairs(CRITERIA_DATA) do
		if criteria.type == criteriaType and (tonumber(criteria.asset) or 0) == assetID then
			matched = true;
			if not Resolvers.CriteriaUsesAccountProgress(criteria) then
				accountOnly = false;
				break;
			end
		end
	end

	cache[cacheKey] = matched and accountOnly or false;
	return cache[cacheKey];
end

function Resolvers.GetSavedCriteriaProgress(criteriaOrID)
	if Resolvers.factionCheckedDB ~= AchievementsCharacterDB then
		Resolvers.CheckFactionChange();
	end
	local criteriaID = type(criteriaOrID) == "table" and criteriaOrID.id or tonumber(criteriaOrID);
	local useAccountProgress = Resolvers.CriteriaUsesAccountProgress(criteriaOrID);
	local ownerDB = useAccountProgress and AchievementsDB or AchievementsCharacterDB;
	local saved = ownerDB.criteria;
	if not saved then
		saved = {};
		ownerDB.criteria = saved;
	end
	local record = criteriaID and saved[criteriaID];
	if record and Private.ValidateSavedRecord and not Private.ValidateSavedRecord(record, "criteria", criteriaID, useAccountProgress, "quantity", "completed") then
		saved[criteriaID] = nil;
		Private.MarkCriteriaTypeChanged(CRITERIA_DATA[criteriaID] and CRITERIA_DATA[criteriaID].type);
		if Private.ReportSavedIntegrityFailure then
			Private.ReportSavedIntegrityFailure("criteria progress");
		end
	end
	return saved;
end

function Resolvers.GetSavedCriteriaAttempts()
	Private.state = Private.state or {};
	Private.state.criteriaAttempts = Private.state.criteriaAttempts or {};
	return Private.state.criteriaAttempts;
end

function Resolvers.GetSavedCriteriaAssetProgress(criteriaOrType, assetID)
	local useAccountProgress = false;
	local criteriaType;
	local resolvedAssetID;
	if type(criteriaOrType) == "table" then
		criteriaType = tonumber(criteriaOrType.type);
		resolvedAssetID = tonumber(criteriaOrType.asset) or 0;
		useAccountProgress = Resolvers.CriteriaUsesAccountProgress(criteriaOrType);
	else
		criteriaType = tonumber(criteriaOrType);
		resolvedAssetID = tonumber(assetID) or 0;
		useAccountProgress = Resolvers.CriteriaAssetUsesAccountProgress(criteriaOrType, assetID);
	end

	local ownerDB = useAccountProgress and AchievementsDB or AchievementsCharacterDB;
	local saved = ownerDB.criteriaAssets;
	if not saved then
		saved = {};
		ownerDB.criteriaAssets = saved;
	end
	local typeProgress = criteriaType and saved[criteriaType];
	local record = typeProgress and typeProgress[resolvedAssetID];
	if record and Private.ValidateSavedRecord and not Private.ValidateSavedRecord(record, "criteriaAsset", tostring(criteriaType) .. ":" .. tostring(resolvedAssetID), useAccountProgress, "quantity", "completed") then
		typeProgress[resolvedAssetID] = nil;
		Private.MarkCriteriaTypeChanged(criteriaType);
		if Private.ReportSavedIntegrityFailure then
			Private.ReportSavedIntegrityFailure("criteria asset progress");
		end
	end
	return saved;
end

function Resolvers.ClearCriteriaAttempt(criteriaID)
	Resolvers.GetSavedCriteriaAttempts()[criteriaID] = nil;
	local battleState = AchievementsCharacterDB.battleState;
	if type(battleState) == "table" and type(battleState.open) == "table" then
		battleState.open[criteriaID] = nil;
	end
end

function Resolvers.GetBattleState()
	local battleState = AchievementsCharacterDB.battleState;
	if type(battleState) ~= "table" then
		battleState = {};
		AchievementsCharacterDB.battleState = battleState;
	end
	if type(battleState.open) ~= "table" then
		battleState.open = {};
	end
	return battleState;
end

-- A world entry can arrive before the instance type or PvP map is readable.
function Resolvers.GetKnownInstance()
	local _, instanceType, _, _, maxPlayers, _, _, mapID = GetInstanceInfo();
	if Private.IsSecret(instanceType) then return nil; end
	mapID = not Private.IsSecret(mapID) and tonumber(mapID) or nil;
	if instanceType == "pvp" or instanceType == "arena" then
		if not mapID or mapID <= 0 then return nil; end
	elseif instanceType ~= "none" and instanceType ~= "party" and instanceType ~= "raid" and instanceType ~= "scenario" then
		return nil;
	end
	-- Some arenas use the generic PvP type. A stale queue flag cannot turn a city or battleground into an arena.
	if instanceType == "pvp" and not Resolvers.battlefieldObjectiveColumns[mapID] and IsActiveBattlefieldArena then
		local active, rated = IsActiveBattlefieldArena();
		if Private.IsSecret(active) then return nil; end
		if active == true then
			if Private.IsSecret(rated) or rated ~= true then return nil; end
			instanceType = "arena";
		end
	end
	return instanceType, mapID, maxPlayers;
end

function Resolvers.GetBattleStartedAt()
	local elapsed;
	if GetBattlefieldInstanceRunTime then
		local runTime = GetBattlefieldInstanceRunTime();
		if not Private.IsSecret(runTime) and type(runTime) == "number" and runTime > 0 then
			elapsed = runTime / 1000;
		end
	end
	if not elapsed and C_PvP and C_PvP.GetActiveMatchDuration then
		local duration = C_PvP.GetActiveMatchDuration();
		if not Private.IsSecret(duration) and type(duration) == "number" and duration > 0 then
			elapsed = duration;
		end
	end
	if not elapsed then
		return nil;
	end
	return GetServerTime() - math.floor(elapsed + 0.5);
end

-- Era/TBC: the third value of the one active battlefield is its instance number; Forever returns the team size there, 0 in battlegrounds.
function Resolvers.GetBattlefieldInstanceNumber()
	if Achievements.IS_FOREVER or type(GetMaxBattlefieldID) ~= "function" or type(GetBattlefieldStatus) ~= "function" then
		return nil;
	end
	local found;
	for index = 1, GetMaxBattlefieldID() do
		local status, _, instanceNumber = GetBattlefieldStatus(index);
		if not Private.IsSecret(status) and status == "active" then
			if found ~= nil then
				return nil;
			end
			found = not Private.IsSecret(instanceNumber) and type(instanceNumber) == "number" and instanceNumber > 0 and instanceNumber or false;
		end
	end
	return found or nil;
end

function Resolvers.IsOtherBattleInstance(battleState)
	local saved, current = tonumber(battleState.instance), Resolvers.GetBattlefieldInstanceNumber();
	return saved ~= nil and current ~= nil and saved ~= current;
end

function Resolvers.IsSameBattle(battleState, mapID)
	local savedStart = tonumber(battleState.startedAt);
	local startedAt = Resolvers.GetBattleStartedAt();
	return tonumber(battleState.mapID) == mapID and savedStart ~= nil and startedAt ~= nil and math.abs(startedAt - savedStart) <= 15 and not Resolvers.IsOtherBattleInstance(battleState);
end

-- Proof of another battle: another instance number, or the saved one ended, starts minutes apart (run time can freeze on the final scoreboard), no winner yet.
function Resolvers.IsNewBattle(battleState, mapID)
	if tonumber(battleState.mapID) == mapID and Resolvers.IsOtherBattleInstance(battleState) then
		return true;
	end
	local savedStart = tonumber(battleState.startedAt);
	local startedAt = Resolvers.GetBattleStartedAt();
	if battleState.decided ~= true or tonumber(battleState.mapID) ~= mapID or not savedStart or not startedAt or math.abs(startedAt - savedStart) <= 180 then
		return false;
	end
	local winner = GetBattlefieldWinner();
	return not Private.IsSecret(winner) and winner == nil;
end

-- On a fresh entry only, columns not yet readable start at zero.
function Resolvers.SeedFreshBattleObjectives(battleState, enteredAt)
	local startedAt = tonumber(battleState.startedAt);
	if not startedAt or enteredAt - startedAt >= 60 then
		return;
	end
	if not battleState.objectives then
		battleState.objectives, battleState.objectivesCheckUntil = {}, enteredAt + 60;
	end
	for _, column in ipairs(Resolvers.battlefieldObjectiveColumns[battleState.mapID] or {}) do
		battleState.objectives[column[1]] = battleState.objectives[column[1]] or 0;
	end
end

-- The clock can still read zero on entry. Only the session that saw the join can retry.
function Resolvers.UpdateBattleStart(battleState)
	if battleState.startedAt then return; end
	battleState.startedAt = Resolvers.GetBattleStartedAt();
	if battleState.startedAt and Resolvers.pendingBattleEntryTime then
		Resolvers.SeedFreshBattleObjectives(battleState, Resolvers.pendingBattleEntryTime);
		Resolvers.pendingBattleEntryTime = nil;
	end
end

function Resolvers.ResetCriteriaProgress(criteriaID)
	criteriaID = tonumber(criteriaID);
	if not criteriaID or criteriaID == 0 then
		return false;
	end

	local savedProgress = Resolvers.GetSavedCriteriaProgress(criteriaID);
	if savedProgress[criteriaID] ~= nil then
		savedProgress[criteriaID] = nil;
		Private.MarkCriteriaTypeChanged(CRITERIA_DATA[criteriaID] and CRITERIA_DATA[criteriaID].type);
	end
	Resolvers.ClearCriteriaAttempt(criteriaID);
	return true;
end

function Resolvers.ResetAchievementCriteriaProgress(achievementID)
	local criteriaTreeIDs = achievementID and data.criteriaByAchievement[achievementID];
	if not criteriaTreeIDs then
		return false;
	end

	local reset = false;
	for _, criteriaTreeID in ipairs(criteriaTreeIDs) do
		local criteriaTree = CRITERIA_TREE_DATA[criteriaTreeID];
		local criteriaID = criteriaTree and criteriaTree.criteriaID;
		if criteriaID and criteriaID ~= 0 then
			reset = Resolvers.ResetCriteriaProgress(criteriaID) or reset;
		end
	end
	return reset;
end

local function GetRequiredQuantity(criteriaTree)
	local requiredQuantity = criteriaTree and criteriaTree.amount or 0;
	if requiredQuantity <= 0 then
		return 1;
	end

	return requiredQuantity;
end

function Resolvers.GetNow()
	return GetTime();
end

function Resolvers.CriteriaAttemptActive(criteria)
	if not criteria or not criteria.startEvent or criteria.startEvent == CRITERIA_START_EVENT.NONE then
		return true;
	end

	local attempt = Resolvers.GetSavedCriteriaAttempts()[criteria.id];
	if not attempt or attempt.active ~= true then
		-- An untimed arena streak lasts until the next ranked loss, even across sessions.
		if criteria.startEvent == CRITERIA_START_EVENT.WIN_RANKED_ARENA_MATCH
			and criteria.failEvent == CRITERIA_FAIL_EVENT.LOSE_RANKED_ARENA_MATCH and (criteria.startTimer or 0) == 0 then
			local progress = Resolvers.GetSavedCriteriaProgress(criteria)[criteria.id];
			return progress ~= nil and (progress.quantity or 0) > 0;
		end
		return false;
	end

	if attempt.expiresAt and Resolvers.GetNow() > attempt.expiresAt then
		Resolvers.ResetCriteriaProgress(criteria.id);
		return false;
	end

	return true;
end

function Resolvers.EventAssetMatches(requiredAsset, assetID)
	requiredAsset = tonumber(requiredAsset) or 0;
	assetID = tonumber(assetID) or 0;
	return requiredAsset == 0 or requiredAsset == assetID;
end

function Resolvers.StartCriteriaAttempt(criteria, keepProgress)
	if not Resolvers.IsClientRecordableCriteria(criteria) then
		return false;
	end

	if not keepProgress and Resolvers.HasCriteriaFlag(criteria, CRITERIA_FLAGS.RESET_ON_START) then
		Resolvers.ResetCriteriaProgress(criteria.id);
	end

	local now = Resolvers.GetNow();
	local startTimer = tonumber(criteria.startTimer) or 0;
	local expiresAt = startTimer > 0 and (now + startTimer) or nil;
	Resolvers.GetSavedCriteriaAttempts()[criteria.id] = {
		active = true,
		startedAt = now,
		expiresAt = expiresAt,
	};
	if criteria.startEvent == CRITERIA_START_EVENT.START_BATTLEGROUND then
		Resolvers.GetBattleState().open[criteria.id] = true;
	end

	if expiresAt then
		local criteriaID = criteria.id;
		C_Timer.After(startTimer, function()
			local attempt = Resolvers.GetSavedCriteriaAttempts()[criteriaID];
			if attempt and attempt.expiresAt == expiresAt then
				Resolvers.ResetCriteriaProgress(criteriaID);
				if Achievements.RefreshCriteriaAchievements then
					Achievements.RefreshCriteriaAchievements(false);
				end
			end
		end);
	end

	return true;
end

function Resolvers.RecordCriteriaStart(startEvent, assetID)
	startEvent = tonumber(startEvent) or CRITERIA_START_EVENT.NONE;
	if startEvent == CRITERIA_START_EVENT.NONE then
		return false;
	end

	local recorded = false;
	for _, criteria in ipairs(Resolvers.GetCriteriaByStartEvent(startEvent)) do
		if criteria.startEvent == startEvent and Resolvers.EventAssetMatches(criteria.startAsset, assetID) then
			recorded = Resolvers.StartCriteriaAttempt(criteria) or recorded;
		end
	end
	return recorded;
end

function Resolvers.RecordCriteriaFail(failEvent, assetID)
	failEvent = tonumber(failEvent) or CRITERIA_FAIL_EVENT.NONE;
	if failEvent == CRITERIA_FAIL_EVENT.NONE then
		return false;
	end

	local recorded = false;
	for _, criteria in ipairs(Resolvers.GetRecordableCriteriaByFailEvent(failEvent)) do
		if Resolvers.IsClientRecordableCriteria(criteria)
			and criteria.failEvent == failEvent
			and Resolvers.EventAssetMatches(criteria.failAsset, assetID)
			and Resolvers.CriteriaAttemptActive(criteria)
		then
			local achievementID = data.achievementByCriteria[criteria.id];
			if achievementID and Resolvers.HasCriteriaFlag(criteria, CRITERIA_FLAGS.FAIL_ACHIEVEMENT) then
				recorded = Resolvers.ResetAchievementCriteriaProgress(achievementID) or recorded;
			else
				recorded = Resolvers.ResetCriteriaProgress(criteria.id) or recorded;
			end
		end
	end
	return recorded;
end

-- Clears battle progress as leaving would, also when the leave was never seen (logout, crash, transfer).
function Resolvers.ResetBattleScopedCriteria(mapID)
	local reset = false;
	for _, criteria in ipairs(Resolvers.GetCriteriaByStartEvent(CRITERIA_START_EVENT.START_BATTLEGROUND)) do
		if Resolvers.IsClientRecordableCriteria(criteria)
			and criteria.failEvent == CRITERIA_FAIL_EVENT.LEAVE_BATTLEGROUND
			and Resolvers.EventAssetMatches(criteria.startAsset, mapID)
			and Resolvers.EventAssetMatches(criteria.failAsset, mapID)
		then
			local achievementID = data.achievementByCriteria[criteria.id];
			if achievementID and Resolvers.HasCriteriaFlag(criteria, CRITERIA_FLAGS.FAIL_ACHIEVEMENT) then
				reset = Resolvers.ResetAchievementCriteriaProgress(achievementID) or reset;
			else
				reset = Resolvers.ResetCriteriaProgress(criteria.id) or reset;
			end
		end
	end
	return reset;
end

function Resolvers.ResumeBattleScopedCriteria(mapID, openCriteria, leaveFailOnly)
	local battleState = Resolvers.GetBattleState();
	battleState.open = {};
	local resumed = false;
	for _, criteria in ipairs(Resolvers.GetCriteriaByStartEvent(CRITERIA_START_EVENT.START_BATTLEGROUND)) do
		if Resolvers.EventAssetMatches(criteria.startAsset, mapID) then
			local failsOnLeave = criteria.failEvent == CRITERIA_FAIL_EVENT.LEAVE_BATTLEGROUND;
			local reopen = failsOnLeave;
			if openCriteria then
				reopen = openCriteria[criteria.id] == true and (failsOnLeave or not leaveFailOnly);
			end
			if reopen then
				resumed = Resolvers.StartCriteriaAttempt(criteria, true) or resumed;
			else
				Resolvers.ClearCriteriaAttempt(criteria.id);
			end
		end
	end
	return resumed;
end

local function BuildResult(completed, quantity, requiredQuantity, characterName, source, eligible, statLabel)
	requiredQuantity = requiredQuantity or 1;
	quantity = quantity or 0;
	return {
		completed = completed == true,
		quantity = math.min(quantity, requiredQuantity),
		rawQuantity = quantity,
		requiredQuantity = requiredQuantity,
		characterName = characterName,
		source = source,
		eligible = eligible ~= false,
		statLabel = statLabel,
	};
end

-- Validating getters only on an existing record: on a miss they would just create empty tables.
local function GetSavedProgressRecord(criteria)
	if not criteria then
		return nil;
	end
	if Resolvers.factionCheckedDB ~= AchievementsCharacterDB then
		Resolvers.CheckFactionChange();
	end

	local ownerDB = Resolvers.CriteriaUsesAccountProgress(criteria) and AchievementsDB or AchievementsCharacterDB;
	-- Gated criteria record progress per-criterion (RecordCriteriaEvent)
	-- so prefer the per-criterion bucket; otherwise the shared per-asset
	-- bucket from an ungated sibling would shadow real progress.
	if not Resolvers.UsesPerCriteriaProgress(criteria) then
		local savedAssets = ownerDB.criteriaAssets;
		local typeProgress = savedAssets and savedAssets[criteria.type];
		if typeProgress and typeProgress[tonumber(criteria.asset) or 0] ~= nil then
			local criteriaTypeProgress = Resolvers.GetSavedCriteriaAssetProgress(criteria)[criteria.type];
			if criteriaTypeProgress and criteria.asset and criteria.asset ~= 0 and criteriaTypeProgress[criteria.asset] then
				return criteriaTypeProgress[criteria.asset];
			end
		end
	end

	local saved = ownerDB.criteria;
	if saved and saved[criteria.id] ~= nil then
		return Resolvers.GetSavedCriteriaProgress(criteria)[criteria.id] or nil;
	end
	return nil;
end

local function ResolveSavedProgress(context)
	local requiredQuantity = context.requiredQuantity or GetRequiredQuantity(context.criteriaTree);
	local savedProgress = GetSavedProgressRecord(context.criteria);
	if not savedProgress then
		return BuildResult(false, 0, requiredQuantity, nil, "saved-progress");
	end

	local quantity = savedProgress.quantity or 0;
	local completed = savedProgress.completed == true or quantity >= requiredQuantity;
	if completed and quantity < requiredQuantity then
		quantity = requiredQuantity;
	end

	return BuildResult(completed, quantity, requiredQuantity, nil, "saved-progress");
end

local function GetCompletedQuestLookup()
	if completedQuestLookupCache then
		return completedQuestLookupCache;
	end

	if not API.GetQuestsCompleted then
		return nil;
	end

	local completedQuests = {};
	API.GetQuestsCompleted(completedQuests);
	completedQuestLookupCache = completedQuests;
	-- Empty means the list has not arrived yet (Forever's wrapper also returns one on failure): ask per quest then.
	Resolvers.completedQuestLookupFilled = next(completedQuests) ~= nil;
	Resolvers.questCountCache = nil;
	return completedQuestLookupCache;
end

local function IsQuestCompleted(questID, completedQuestLookup)
	if completedQuestLookup then
		if completedQuestLookup[questID] then
			return true;
		end
		if completedQuestLookup == completedQuestLookupCache and Resolvers.completedQuestLookupFilled then
			return false;
		end
	end

	Resolvers.evaluationVolatile = true;
	return C_QuestLog.IsQuestFlaggedCompleted(questID) == true;
end

local function CountCompletedQuestIDs(questIDs)
	if not questIDs or #questIDs == 0 then
		return nil;
	end

	local completedQuestLookup = GetCompletedQuestLookup();
	local countCache;
	if completedQuestLookup and completedQuestLookup == completedQuestLookupCache and Resolvers.completedQuestLookupFilled then
		countCache = Resolvers.questCountCache;
		if not countCache then
			countCache = {};
			Resolvers.questCountCache = countCache;
		end
		if countCache[questIDs] then
			return countCache[questIDs];
		end
	end
	local completedCount = 0;
	for _, questID in ipairs(questIDs) do
		if IsQuestCompleted(questID, completedQuestLookup) then
			completedCount = completedCount + 1;
		end
	end
	if countCache then
		countCache[questIDs] = completedCount;
	end

	return completedCount;
end

local function CountAllCompletedQuests()
	local completedQuestLookup = GetCompletedQuestLookup();
	if not completedQuestLookup then
		return nil;
	end
	local countCache = Resolvers.questCountCache;
	if countCache and countCache.all and completedQuestLookup == completedQuestLookupCache then
		return countCache.all;
	end

	local completedCount = 0;
	for questID in pairs(completedQuestLookup) do
		completedCount = completedCount + 1;
	end
	if completedQuestLookup == completedQuestLookupCache then
		countCache = countCache or {};
		Resolvers.questCountCache = countCache;
		countCache.all = completedCount;
	end

	return completedCount;
end

local function CountCompletedQuestsInArea(areaID)
	local questIDs = questAreaQuests[areaID];
	return CountCompletedQuestIDs(questIDs);
end

local function CountCompletedQuestsInSort(questSortID)
	local questIDs = questSortQuests[questSortID];
	return CountCompletedQuestIDs(questIDs);
end

local function ResolveCompletedQuest(context)
	local criteria = context.criteria;
	local requiredQuantity = context.requiredQuantity or GetRequiredQuantity(context.criteriaTree);
	if not criteria or not criteria.asset or criteria.asset == 0 then
		return ResolveSavedProgress(context);
	end
	if Resolvers.UsesPerCriteriaProgress(criteria) then
		return ResolveSavedProgress(context);
	end

	local completed = IsQuestCompleted(criteria.asset, GetCompletedQuestLookup());
	return BuildResult(completed, completed and requiredQuantity or 0, requiredQuantity, nil, "quest-completed");
end

local function ResolvePlayerLevel(context)
	if context.achievement and Private.IsFeatOfStrengthAchievement(context.achievement) then
		return ResolveSavedProgress(context);
	end

	local requiredQuantity = context.requiredQuantity or GetRequiredQuantity(context.criteriaTree);
	local playerLevel = Private.GetPlayerLevel and Private.GetPlayerLevel() or UnitLevel("player") or 1;
	local playerName = UnitName("player");
	return BuildResult(playerLevel >= requiredQuantity, playerLevel, requiredQuantity, playerName, "player-level");
end

local function ResolveAchievementCompleted(context)
	local criteria = context.criteria;
	local requiredQuantity = context.requiredQuantity or GetRequiredQuantity(context.criteriaTree);
	if not criteria or not criteria.asset or criteria.asset == 0 or not ACHIEVEMENT_DATA[criteria.asset] then
		return ResolveSavedProgress(context);
	end

	local completed = Private.GetAchievementState(criteria.asset) == true;
	return BuildResult(completed, completed and requiredQuantity or 0, requiredQuantity, nil, "achievement-completed");
end

local function ResolveTotalQuestsCompleted(context)
	local requiredQuantity = context.requiredQuantity or GetRequiredQuantity(context.criteriaTree);
	local completedCount = CountAllCompletedQuests();
	if not completedCount then
		return ResolveSavedProgress(context);
	end

	return BuildResult(completedCount >= requiredQuantity, completedCount, requiredQuantity, nil, "quests-completed");
end

local function DailyQuestCount()
	if not GetDailyQuestsCompleted then return nil; end
	local count = GetDailyQuestsCompleted();
	if Private.IsSecret(count) or type(count) ~= "number" then return nil; end
	return count;
end

local function ResolveDailyQuestsCompleted(context)
	local criteria = context.criteria;
	local requiredQuantity = context.requiredQuantity or GetRequiredQuantity(context.criteriaTree);
	if Resolvers.UsesPerCriteriaProgress(criteria) then
		return ResolveSavedProgress(context);
	end
	-- Turn-ins accumulate under asset zero. Today's count can overlap that total.
	local saved = Resolvers.GetSavedCriteriaAssetProgress(criteria)[CRITERIA_TYPE.DAILY_QUESTS_COMPLETED];
	local total = saved and saved[0] and saved[0].quantity or 0;
	local observed = AchievementsCharacterDB and AchievementsCharacterDB.dailyQuestsCompletedLastSeen;
	local completedCount = math.max(total, DailyQuestCount() or 0, tonumber(observed) or 0);
	return BuildResult(completedCount >= requiredQuantity, completedCount, requiredQuantity, nil, "daily-quests-completed");
end

local function ResolveCompletedQuestsInArea(context)
	local criteria = context.criteria;
	local requiredQuantity = context.requiredQuantity or GetRequiredQuantity(context.criteriaTree);
	if not criteria or not criteria.asset or criteria.asset == 0 then
		return ResolveSavedProgress(context);
	end

	local completedCount = CountCompletedQuestsInArea(criteria.asset);
	if not completedCount then
		return ResolveSavedProgress(context);
	end

	return BuildResult(completedCount >= requiredQuantity, completedCount, requiredQuantity, nil, "quests-completed-in-area");
end

local function ResolveCompletedQuestsInSort(context)
	local criteria = context.criteria;
	local requiredQuantity = context.requiredQuantity or GetRequiredQuantity(context.criteriaTree);
	if not criteria or not criteria.asset or criteria.asset == 0 then
		return ResolveSavedProgress(context);
	end

	local completedCount = CountCompletedQuestsInSort(criteria.asset);
	if not completedCount then
		return ResolveSavedProgress(context);
	end

	return BuildResult(completedCount >= requiredQuantity, completedCount, requiredQuantity, nil, "quests-completed-in-sort");
end

local function ResolveRevealedWorldMapOverlay(context)
	local criteria = context.criteria;
	local requiredQuantity = context.requiredQuantity or GetRequiredQuantity(context.criteriaTree);
	if not criteria or not criteria.asset or criteria.asset == 0 then
		return ResolveSavedProgress(context);
	end

	local explored = IsWorldMapOverlayExplored(criteria.asset);
	if explored == nil then
		return ResolveSavedProgress(context);
	end

	return BuildResult(explored, explored and requiredQuantity or 0, requiredQuantity, nil, "world-map-overlay-revealed");
end

local function ResolveKnownSpell(context)
	local criteria = context.criteria;
	local requiredQuantity = context.requiredQuantity or GetRequiredQuantity(context.criteriaTree);
	if not criteria or not criteria.asset or criteria.asset == 0 then
		return ResolveSavedProgress(context);
	end

	local known = IsKnownSpell(criteria.asset);
	if known == nil then
		return ResolveSavedProgress(context);
	end

	return BuildResult(known, known and requiredQuantity or 0, requiredQuantity, nil, "spell-known");
end

local function ResolveSkillRaised(context)
	local criteria = context.criteria;
	local requiredQuantity = context.requiredQuantity or GetRequiredQuantity(context.criteriaTree);
	if not criteria or not criteria.asset or criteria.asset == 0 then
		return ResolveSavedProgress(context);
	end

	local skillLineState = GetSkillLineState(criteria.asset);
	if not skillLineState then
		return ResolveSavedProgress(context);
	end

	return BuildResult(skillLineState.rank >= requiredQuantity, skillLineState.rank, requiredQuantity, nil, "skill-raised");
end

local function ResolveSkillStep(context)
	local criteria = context.criteria;
	local requiredQuantity = context.requiredQuantity or GetRequiredQuantity(context.criteriaTree);
	if not criteria or not criteria.asset or criteria.asset == 0 then
		return ResolveSavedProgress(context);
	end

	local skillLineState = GetSkillLineState(criteria.asset);
	if not skillLineState then
		return ResolveSavedProgress(context);
	end

	local skillStep = GetSkillLineStep(skillLineState);
	if criteria.asset == Resolvers.genericRidingSkillLineID and skillStep < requiredQuantity then
		for index = 1, #Resolvers.classicRidingSkillSpells do
			if IsKnownSpell(Resolvers.classicRidingSkillSpells[index]) then
				skillStep = requiredQuantity;
				break;
			end
		end
	end

	return BuildResult(skillStep >= requiredQuantity, skillStep, requiredQuantity, nil, "skill-step");
end

local function ResolveSpellFromSkillLine(context)
	local criteria = context.criteria;
	local requiredQuantity = context.requiredQuantity or GetRequiredQuantity(context.criteriaTree);
	if not criteria or not criteria.asset or criteria.asset == 0 then
		return ResolveSavedProgress(context);
	end

	local spellIDs = SKILL_LINE_ABILITY_DATA[criteria.asset];
	if not spellIDs or #spellIDs == 0 then
		return ResolveSavedProgress(context);
	end

	local known = 0;
	for index = 1, #spellIDs do
		if IsKnownSpell(spellIDs[index]) then
			known = known + 1;
		end
	end

	if criteria.asset == Resolvers.companionPetSkillLineID then
		known = math.max(known, Resolvers.CountOwnedCompanionPetItems());
	end

	return BuildResult(known >= requiredQuantity, known, requiredQuantity, nil, "spell-from-skill-line");
end

local function ResolveReachedPVPRank(context)
	local criteria = context.criteria;
	local requiredQuantity = context.requiredQuantity or GetRequiredQuantity(context.criteriaTree);
	local requiredRank = (criteria and criteria.asset) or requiredQuantity;
	if not requiredRank or requiredRank == 0 then
		return ResolveSavedProgress(context);
	end

	local function NormalizePVPRank(apiRank)
		apiRank = tonumber(apiRank) or 0;
		if apiRank > 4 then
			return apiRank - 4;
		end
		return 0;
	end

	local _, _, lifetimeRank = GetPVPLifetimeStats();
	local highestRank = NormalizePVPRank(lifetimeRank);
	if highestRank == 0 and UnitPVPRank then
		highestRank = NormalizePVPRank(UnitPVPRank("player"));
	end

	return BuildResult(highestRank >= requiredRank, highestRank, requiredRank, nil, "pvp-rank");
end

local function ResolveDeathsInArea(context)
	local criteria = context.criteria;
	local requiredQuantity = context.requiredQuantity or GetRequiredQuantity(context.criteriaTree);
	if not criteria or not criteria.asset or criteria.asset == 0 then
		return ResolveSavedProgress(context);
	end

	local criteriaAssetProgress = Resolvers.GetSavedCriteriaAssetProgress(criteria);
	local typeProgress = criteriaAssetProgress[criteria.type];
	local record = typeProgress and typeProgress[criteria.asset];
	local quantity = (record and record.quantity) or 0;
	local completed = (record and record.completed == true) or quantity >= requiredQuantity;
	return BuildResult(completed, quantity, requiredQuantity, nil, "deaths-in-area");
end

local function ResolveAssetCounter(context, sourceLabel)
	local criteria = context.criteria;
	local requiredQuantity = context.requiredQuantity or GetRequiredQuantity(context.criteriaTree);
	if not criteria then
		return ResolveSavedProgress(context);
	end
	-- Statistics such as 2v2 wins share a map with other brackets. Only their own counter passed the filter.
	if Resolvers.UsesPerCriteriaProgress(criteria) then
		return ResolveSavedProgress(context);
	end

	local assetKey = criteria.asset or 0;
	local criteriaAssetProgress = Resolvers.GetSavedCriteriaAssetProgress(criteria);
	local typeProgress = criteriaAssetProgress[criteria.type];
	local record = typeProgress and typeProgress[assetKey];
	local quantity = (record and record.quantity) or 0;
	local completed = (record and record.completed == true) or quantity >= requiredQuantity;
	return BuildResult(completed, quantity, requiredQuantity, nil, sourceLabel);
end

local function ResolveDieAnywhere(context)
	return ResolveAssetCounter(context, "die-anywhere");
end

local function ResolveDieInInstanceWithMaxPlayers(context)
	return ResolveAssetCounter(context, "die-in-instance-max-players");
end

local function ResolveParticipateInBattleground(context)
	return ResolveAssetCounter(context, "participate-in-battleground");
end

local function ResolveReputationGained(context)
	local criteria = context.criteria;
	local requiredQuantity = context.requiredQuantity or GetRequiredQuantity(context.criteriaTree);
	if not criteria or not criteria.asset or criteria.asset == 0 then
		return ResolveSavedProgress(context);
	end

	local factionState = GetFactionStateByID(criteria.asset);
	if not factionState then
		return ResolveSavedProgress(context);
	end

	local quantity = factionState.barValue or 0;
	if requiredQuantity <= 8 then
		quantity = factionState.standingID or 0;
	elseif requiredQuantity >= 42000 and (factionState.standingID or 0) >= 8 then
		quantity = math.max(quantity, requiredQuantity);
	end

	return BuildResult(quantity >= requiredQuantity, quantity, requiredQuantity, nil, "reputation-gained");
end

local function ResolveFactionCount(context, countKey, source)
	local requiredQuantity = context.requiredQuantity or GetRequiredQuantity(context.criteriaTree);
	local factionCounts = GetFactionCounts();
	if not factionCounts then
		return ResolveSavedProgress(context);
	end

	local quantity = factionCounts[countKey] or 0;
	return BuildResult(quantity >= requiredQuantity, quantity, requiredQuantity, nil, source);
end

local function ResolveTotalExaltedFactions(context)
	return ResolveFactionCount(context, "exalted", "total-exalted-factions");
end

local function ResolveTotalReveredFactions(context)
	return ResolveFactionCount(context, "revered", "total-revered-factions");
end

local function ResolveTotalHonoredFactions(context)
	return ResolveFactionCount(context, "honored", "total-honored-factions");
end

local function ResolveTotalFactionsEncountered(context)
	return ResolveFactionCount(context, "encountered", "total-factions-encountered");
end

local function ApplySavedProgressQuantity(context, quantity, requiredQuantity)
	local savedProgress = GetSavedProgressRecord(context.criteria);
	if not savedProgress then
		return quantity;
	end

	if savedProgress.completed == true then
		return math.max(quantity or 0, requiredQuantity or 1);
	end

	return math.max(quantity or 0, savedProgress.quantity or 0);
end

local function ResolveOwnedItemCount(context, source)
	local criteria = context.criteria;
	local requiredQuantity = context.requiredQuantity or GetRequiredQuantity(context.criteriaTree);
	if not criteria or not criteria.asset or criteria.asset == 0 then
		return ResolveSavedProgress(context);
	end

	local quantity = GetOwnedItemCount(criteria.asset);
	if quantity == nil then
		return ResolveSavedProgress(context);
	end

	quantity = ApplySavedProgressQuantity(context, quantity, requiredQuantity);
	return BuildResult(quantity >= requiredQuantity, quantity, requiredQuantity, nil, source);
end

local function ResolveAcquireItem(context)
	return ResolveOwnedItemCount(context, "item-owned");
end

local function ResolveEquipItem(context)
	local criteria = context.criteria;
	local requiredQuantity = context.requiredQuantity or GetRequiredQuantity(context.criteriaTree);
	if not criteria or not criteria.asset or criteria.asset == 0 then
		return ResolveSavedProgress(context);
	end

	local quantity = GetEquippedItemCount(criteria.asset);
	if quantity == nil then
		return ResolveSavedProgress(context);
	end

	quantity = ApplySavedProgressQuantity(context, quantity, requiredQuantity);
	return BuildResult(quantity >= requiredQuantity, quantity, requiredQuantity, nil, "item-equipped");
end

-- Type 49 EQUIP_ITEM_IN_SLOT: criteria.asset is Blizzard's zero-based
-- equipment slot ID (0=head, 1=neck, ...), while Classic inventory APIs use
-- one-based inventory slots (1=head, 2=neck, ...). Modifier
-- trees gate on the equipped item's quality (cond 14) / item level (cond 3).
-- We evaluate the slot's current item against the criterion's modifier tree
-- live so the criterion flips on as soon as the player is wearing a qualifying
-- item, and PLAYER_EQUIPMENT_CHANGED additionally records a discrete event
-- through RecordEquippedItemSlot (so per-criterion saved progress sticks).
local function CriteriaSlotToInventorySlot(criteriaSlot)
	criteriaSlot = tonumber(criteriaSlot);
	return criteriaSlot and (criteriaSlot + 1) or nil;
end

local function InventorySlotToCriteriaSlot(inventorySlot)
	inventorySlot = tonumber(inventorySlot);
	return inventorySlot and (inventorySlot - 1) or nil;
end

local function BuildInventorySlotItemContext(inventorySlot, criteriaSlot)
	if inventorySlot == nil then return nil, "invalid-slot"; end
	local link = GetInventoryItemLink("player", inventorySlot);
	if not link then return nil, "empty-slot"; end
	local itemID = type(link) == "string" and tonumber(string.match(link, "item:(%d+)")) or nil;
	local _, _, quality, ilvl = API.GetItemInfo(link);
	local itemRecord = itemID and ITEM_DATA[itemID];
	return {
		slot = criteriaSlot,
		inventorySlot = inventorySlot,
		itemID = itemID,
		itemQuality = quality or (itemRecord and itemRecord.quality),
		itemLevel = ilvl,
	};
end

local function BuildSlotItemContext(criteriaSlot)
	return BuildInventorySlotItemContext(CriteriaSlotToInventorySlot(criteriaSlot), tonumber(criteriaSlot) or 0);
end

local function IsAchievementSavedComplete(achievementID)
	if not achievementID or not Private.GetSavedCompletions then
		return false;
	end
	local savedState = Private.GetSavedCompletions(achievementID)[achievementID];
	if Private.IsSavedCompletionComplete then
		return Private.IsSavedCompletionComplete(savedState) == true;
	end
	return tonumber(savedState and savedState.ts) ~= nil;
end

local function ResolveEquipItemInSlot(context)
	local criteria = context.criteria;
	local requiredQuantity = context.requiredQuantity or GetRequiredQuantity(context.criteriaTree);
	if not criteria or criteria.asset == nil then
		return ResolveSavedProgress(context);
	end

	local ctx, reason = BuildSlotItemContext(criteria.asset);
	if ctx and (criteria.modifierTree == 0 or EvaluateCriteriaModifier(criteria, ctx)) then
		return BuildResult(true, requiredQuantity, requiredQuantity, nil, "slot-equipped");
	end
	if reason == "api-unavailable" then
		return ResolveSavedProgress(context);
	end
	if not IsAchievementSavedComplete(context.achievementID) then
		Resolvers.ResetCriteriaProgress(criteria.id);
	end

	return BuildResult(false, 0, requiredQuantity, nil, "slot-equipped");
end

function Resolvers.HasEquipItemCriteriaAsset(itemID)
	itemID = tonumber(itemID);
	if not itemID then
		return false;
	end
	if not Resolvers.equipItemCriteriaAssets then
		local assets = {};
		for _, criteria in pairs(CRITERIA_DATA) do
			if criteria.type == CRITERIA_TYPE.EQUIP_ITEM and criteria.asset and criteria.asset ~= 0 and Resolvers.IsClientRecordableCriteria(criteria) then
				assets[criteria.asset] = true;
			end
		end
		Resolvers.equipItemCriteriaAssets = assets;
	end
	return Resolvers.equipItemCriteriaAssets[itemID] == true;
end

function Resolvers.RecordEquippedItemSlot(slot)
	if slot == nil then
		local recorded = false;
		-- Sweep all standard inventory slots (head=1..tabard=19).
		for s = 1, 19 do
			recorded = Resolvers.RecordEquippedItemSlot(s) or recorded;
		end
		return recorded;
	end
	local criteriaSlot = InventorySlotToCriteriaSlot(slot);
	local ctx = BuildInventorySlotItemContext(slot, criteriaSlot);
	if not ctx then return false; end
	local recorded = false;
	if ctx.itemID and Resolvers.SetCriteriaAssetProgressMax and Resolvers.HasEquipItemCriteriaAsset(ctx.itemID) then
		recorded = Resolvers.SetCriteriaAssetProgressMax(CRITERIA_TYPE.EQUIP_ITEM, ctx.itemID, 1) or recorded;
	end
	if RecordCriteriaEvent then
		recorded = RecordCriteriaEvent(CRITERIA_TYPE.EQUIP_ITEM_IN_SLOT, criteriaSlot, ctx) or recorded;
	end
	return recorded;
end

function Resolvers.GetWorldStateScanMapID(ctx)
	if type(ctx) == "table" and not Private.IsSecret(ctx.mapID) and ctx.mapID then
		return Resolvers.ResolveWorldStateMapID(ctx.mapID);
	end
	local ok, _, _, _, _, _, _, _, instanceMapID = pcall(GetInstanceInfo);
	local mapID = ok and Resolvers.ResolveWorldStateMapID(instanceMapID) or nil;
	if mapID then
		return mapID;
	end
	ok, instanceMapID = pcall(GetCurrentZoneAreaID);
	mapID = ok and Resolvers.ResolveWorldStateMapID(instanceMapID) or nil;
	if mapID then
		return mapID;
	end
	local mapUtil = rawget and rawget(_G, "MapUtil") or nil;
	if type(mapUtil) == "table" and type(mapUtil.GetDisplayableMapForPlayer) == "function" then
		local ok, uiMapID = pcall(mapUtil.GetDisplayableMapForPlayer);
		local mapID = ok and Resolvers.ResolveWorldStateMapID(uiMapID) or nil;
		if mapID then
			return mapID;
		end
	end
	local mapID = Resolvers.GetActiveBattlefieldMapID and Resolvers.GetActiveBattlefieldMapID() or nil;
	if mapID then
		return mapID;
	end
	mapID = Resolvers.GetZoneWorldStateMapID and Resolvers.GetZoneWorldStateMapID() or nil;
	if mapID then
		return mapID;
	end
	return nil;
end

function Resolvers.GetWorldStateMapCache(ctx, cacheName)
	local mapID = Resolvers.GetWorldStateScanMapID(ctx);
	if not mapID or not Private.state then
		return nil;
	end
	local byMap = Private.state[cacheName];
	return type(byMap) == "table" and byMap[mapID] or nil;
end

function Resolvers.PrepareWorldStateScanCache(mapID)
	Private.state = Private.state or {};
	Private.state.worldStateValues = {};
	Private.state.worldStateValuesByMap = Private.state.worldStateValuesByMap or {};
	Private.state.worldStateExpressionsByMap = Private.state.worldStateExpressionsByMap or {};
	Private.state.uiWidgetWorldStateTexts = {};
	Private.state.areaPoiWorldStateInfos = {};
	local values = Private.state.worldStateValues;
	local expressions = {};
	if mapID then
		Private.state.worldStateValuesByMap[mapID] = values;
		Private.state.worldStateExpressionsByMap[mapID] = expressions;
	end
	return values, expressions;
end

function Resolvers.GetWorldStateTextFaction(text, icon, tooltip)
	local localizedSource = tostring(text or "") .. " " .. tostring(tooltip or "");
	local faction = Resolvers.GetFactionFromLocalizedText(localizedSource);
	if faction then
		return faction;
	end
	faction = Resolvers.GetFactionFromStableAssetText(tostring(icon or "") .. " " .. tostring(tooltip or ""));
	if faction then
		return faction;
	end
	if Resolvers.IsEnglishClientLocale() then
		return Resolvers.GetFactionFromStableAssetText(localizedSource);
	end
	return nil;
end

function Resolvers.GetArathiScoreState(mapID)
	if mapID ~= 529 then
		return nil;
	end
	Private.state = Private.state or {};
	Private.state.arathiScoreStatesByMap = Private.state.arathiScoreStatesByMap or {};
	Private.state.arathiScoreStatesByMap[mapID] = Private.state.arathiScoreStatesByMap[mapID] or {};
	return Private.state.arathiScoreStatesByMap[mapID];
end

function Resolvers.ResetArathiScoreState(scoreState)
	if type(scoreState) ~= "table" then
		return;
	end
	scoreState.alliancePoints = nil;
	scoreState.hordePoints = nil;
	scoreState.allianceBases = nil;
	scoreState.hordeBases = nil;
	scoreState.allianceHad500Deficit = nil;
	scoreState.hordeHad500Deficit = nil;
	scoreState.allianceComebackWon = nil;
	scoreState.hordeComebackWon = nil;
end

function Resolvers.ApplyArathiScoreHistory(mapID, expressions, values)
	local scoreState = Resolvers.GetArathiScoreState(mapID);
	if not scoreState then
		return;
	end
	local alliancePoints = tonumber(scoreState.alliancePoints);
	local hordePoints = tonumber(scoreState.hordePoints);
	if not alliancePoints or not hordePoints then
		return;
	end
	if scoreState.lastAlliancePoints and scoreState.lastHordePoints and (alliancePoints < scoreState.lastAlliancePoints or hordePoints < scoreState.lastHordePoints) then
		Resolvers.ResetArathiScoreState(scoreState);
		scoreState.alliancePoints = alliancePoints;
		scoreState.hordePoints = hordePoints;
	end
	if hordePoints - alliancePoints >= 500 then
		scoreState.allianceHad500Deficit = true;
	elseif alliancePoints - hordePoints >= 500 then
		scoreState.hordeHad500Deficit = true;
	end
	if alliancePoints >= 1600 and scoreState.allianceHad500Deficit then
		scoreState.allianceComebackWon = true;
		expressions[5809] = true;
		values[3645] = 1;
	elseif hordePoints >= 1600 and scoreState.hordeHad500Deficit then
		scoreState.hordeComebackWon = true;
		expressions[5810] = true;
		values[3644] = 1;
	end
	if scoreState.allianceComebackWon then
		expressions[5809] = true;
		values[3645] = 1;
	end
	if scoreState.hordeComebackWon then
		expressions[5810] = true;
		values[3644] = 1;
	end
	scoreState.lastAlliancePoints = alliancePoints;
	scoreState.lastHordePoints = hordePoints;
end

function Resolvers.RecordArathiScoreText(text, icon, tooltip, expressions, values)
	local bases, points = Resolvers.ParseResourceScoreText(text, 5);
	if not bases and not points then
		return;
	end
	local faction = Resolvers.GetWorldStateTextFaction(text, icon, tooltip);
	local scoreState = Resolvers.GetArathiScoreState(529);
	if faction == "Alliance" then
		if bases then
			values[1779] = bases;
			if scoreState then scoreState.allianceBases = bases; end
		end
		if points then
			values[1776] = points;
			if scoreState then scoreState.alliancePoints = points; end
		end
	elseif faction == "Horde" then
		if bases then
			values[1778] = bases;
			if scoreState then scoreState.hordeBases = bases; end
		end
		if points then
			values[1777] = points;
			if scoreState then scoreState.hordePoints = points; end
		end
	end
	if bases == 5 then expressions[5717] = true; end
	Resolvers.ApplyArathiScoreHistory(529, expressions, values);
end

function Resolvers.RecordEyeOfTheStormScoreText(text, icon, tooltip, expressions, values)
	local bases, points = Resolvers.ParseResourceScoreText(text, 4);
	local faction = Resolvers.GetWorldStateTextFaction(text, icon, tooltip);
	if faction == "Alliance" then
		if bases then values[2752] = bases; end
		if points then values[2749] = points; end
	elseif faction == "Horde" then
		if bases then values[2753] = bases; end
		if points then values[2750] = points; end
	end
	if bases == 4 then expressions[5719] = true; end
end

function Resolvers.RecordWarsongScoreText(text, icon, tooltip, values)
	if type(text) ~= "string" then
		return;
	end
	local captures = tonumber(string.match(text, "^(%d+)%s*/%s*3$")) or tonumber(string.match(text, "(%d+)%s*/%s*3"));
	if captures == nil then
		return;
	end
	local faction = Resolvers.GetWorldStateTextFaction(text, icon, tooltip);
	if faction == "Alliance" then
		values[1582] = captures;
	elseif faction == "Horde" then
		values[1581] = captures;
	end
end

function Resolvers.RecordKnownWorldStateText(text, mapID, expressions, values, icon, tooltip)
	if Private.IsSecret(text) or Private.IsSecret(icon) or Private.IsSecret(tooltip) or type(text) ~= "string" or text == "" then
		return;
	end
	if Private.state and Private.state.uiWidgetWorldStateTexts then
		local texts = Private.state.uiWidgetWorldStateTexts;
		if #texts < 30 then
			texts[#texts + 1] = text;
		end
	end
	if mapID == 566 then
		Resolvers.RecordEyeOfTheStormScoreText(text, icon, tooltip, expressions, values);
	elseif mapID == 529 then
		Resolvers.RecordArathiScoreText(text, icon, tooltip, expressions, values);
	elseif mapID == 489 then
		local faction = Resolvers.GetWorldStateTextFaction(text, icon, tooltip);
		local numbers = Resolvers.ExtractTextIntegers(text);
		if faction == "Horde" and numbers[1] then values[1581] = numbers[1]; end
		if faction == "Alliance" and numbers[1] then values[1582] = numbers[1]; end
		Resolvers.RecordWarsongScoreText(text, icon, tooltip, values);
	end
end

function Resolvers.GetFirstInfoField(info, ...)
	for index = 1, select("#", ...) do
		local value = info[select(index, ...)];
		if Private.IsSecret(value) or value then
			return value;
		end
	end
	return nil;
end

function Resolvers.RecordWorldStateInfoStrings(info, mapID, expressions, values, depth)
	if type(info) ~= "table" then
		return;
	end
	depth = (depth or 0) + 1;
	if depth > 3 then
		return;
	end
	local icon = Resolvers.GetFirstInfoField(info, "icon", "iconTexture", "atlasName", "texture", "textureKit");
	local tooltip = Resolvers.GetFirstInfoField(info, "tooltip", "tooltipText", "name", "description");
	for _, value in pairs(info) do
		if type(value) == "string" then
			Resolvers.RecordKnownWorldStateText(value, mapID, expressions, values, icon, tooltip);
		elseif type(value) == "table" then
			Resolvers.RecordWorldStateInfoStrings(value, mapID, expressions, values, depth);
		end
	end
end

Resolvers.uiWidgetVisualizationGetters = Resolvers.uiWidgetVisualizationGetters or {
	"GetIconAndTextWidgetVisualizationInfo",
	"GetCaptureBarWidgetVisualizationInfo",
	"GetStatusBarWidgetVisualizationInfo",
	"GetDoubleStatusBarWidgetVisualizationInfo",
	"GetIconTextAndBackgroundWidgetVisualizationInfo",
	"GetDoubleIconAndTextWidgetVisualizationInfo",
	"GetStackedResourceTrackerWidgetVisualizationInfo",
	"GetIconTextAndCurrenciesWidgetVisualizationInfo",
	"GetTextWithStateWidgetVisualizationInfo",
	"GetHorizontalCurrenciesWidgetVisualizationInfo",
	"GetBulletTextListWidgetVisualizationInfo",
	"GetScenarioHeaderCurrenciesAndBackgroundWidgetVisualizationInfo",
	"GetTextureWithStateVisualizationInfo",
};

function Resolvers.RecordUIWidgetWorldStateScan(mapID, expressions, values)
	local widgetManager = rawget and rawget(_G, "C_UIWidgetManager") or nil;
	if type(widgetManager) ~= "table" or type(widgetManager.GetAllWidgetsBySetID) ~= "function" then
		return;
	end
	local setIDs = {};
	local seen = {};
	local function addSetID(setID)
		setID = tonumber(setID);
		if setID and setID > 0 and not seen[setID] then
			seen[setID] = true;
			setIDs[#setIDs + 1] = setID;
		end
	end
	if type(widgetManager.GetTopCenterWidgetSetID) == "function" then
		local ok, setID = pcall(widgetManager.GetTopCenterWidgetSetID);
		if ok then addSetID(setID); end
	end
	if type(widgetManager.GetBelowMinimapWidgetSetID) == "function" then
		local ok, setID = pcall(widgetManager.GetBelowMinimapWidgetSetID);
		if ok then addSetID(setID); end
	end
	for _, setID in ipairs(setIDs) do
		local ok, widgets = pcall(widgetManager.GetAllWidgetsBySetID, setID);
		if ok and type(widgets) == "table" then
			for _, widgetInfo in ipairs(widgets) do
				local widgetID = type(widgetInfo) == "table" and widgetInfo.widgetID;
				if widgetID then
					for _, getterName in ipairs(Resolvers.uiWidgetVisualizationGetters) do
						local getter = widgetManager[getterName];
						if type(getter) == "function" then
							local infoOK, visualizationInfo = pcall(getter, widgetID);
							if infoOK and type(visualizationInfo) == "table" then
								Resolvers.RecordWorldStateInfoStrings(visualizationInfo, mapID, expressions, values);
							end
						end
					end
				end
			end
		end
	end
end

Resolvers.worldStateInstanceToUiMapID = Resolvers.worldStateInstanceToUiMapID or {
	[30] = 1459,
	[489] = 1460,
	[529] = 1461,
	[566] = 1956,
};

Resolvers.worldStateUiMapToInstanceID = Resolvers.worldStateUiMapToInstanceID or {
	[1459] = 30,
	[1460] = 489,
	[1461] = 529,
	[1956] = 566,
};

Resolvers.worldStateZoneNameToInstanceID = Resolvers.worldStateZoneNameToInstanceID or {
	["alterac valley"] = 30,
	["warsong gulch"] = 489,
	["arathi basin"] = 529,
	["eye of the storm"] = 566,
};

function Resolvers.GetWorldStateZoneNameLookup()
	if Resolvers.worldStateZoneNameLookup then
		return Resolvers.worldStateZoneNameLookup;
	end
	local lookup = {};
	for instanceMapID, uiMapID in pairs(Resolvers.worldStateInstanceToUiMapID or {}) do
		local uiMapName = Resolvers.GetClientLocaleText("uiMaps", uiMapID, "name");
		if uiMapName then
			lookup[Resolvers.LocaleLower(uiMapName)] = instanceMapID;
		end
	end
	if Resolvers.IsEnglishClientLocale() then
		for zoneName, instanceMapID in pairs(Resolvers.worldStateZoneNameToInstanceID or {}) do
			lookup[zoneName] = instanceMapID;
		end
	end
	Resolvers.worldStateZoneNameLookup = lookup;
	return lookup;
end

function Resolvers.ResolveWorldStateMapID(mapID)
	if Private.IsSecret(mapID) then return nil; end
	mapID = tonumber(mapID);
	if not mapID or mapID == 0 then
		return nil;
	end
	if Resolvers.worldStateInstanceToUiMapID and Resolvers.worldStateInstanceToUiMapID[mapID] then
		return mapID;
	end
	if Resolvers.worldStateUiMapToInstanceID and Resolvers.worldStateUiMapToInstanceID[mapID] then
		return Resolvers.worldStateUiMapToInstanceID[mapID];
	end
	return nil;
end

function Resolvers.GetWorldStateMapIDFromName(name)
	if Private.IsSecret(name) or type(name) ~= "string" or name == "" then
		return nil;
	end
	local lookup = Resolvers.GetWorldStateZoneNameLookup();
	return lookup and lookup[Resolvers.LocaleLower(name)] or nil;
end

function Resolvers.GetActiveBattlefieldMapID()
	local maxGetter = rawget and rawget(_G, "GetMaxBattlefieldID") or nil;
	local statusGetter = rawget and rawget(_G, "GetBattlefieldStatus") or nil;
	if type(maxGetter) ~= "function" or type(statusGetter) ~= "function" then
		return nil;
	end
	local maxOK, maxBattlefields = pcall(maxGetter);
	if not maxOK or Private.IsSecret(maxBattlefields) or type(maxBattlefields) ~= "number" then
		return nil;
	end
	for battlefieldIndex = 1, maxBattlefields do
		local ok, status, mapName = pcall(statusGetter, battlefieldIndex);
		if ok and not Private.IsSecret(status) and status == "active" then
			local mapID = Resolvers.GetWorldStateMapIDFromName(mapName);
			if mapID then
				return mapID;
			end
		end
	end
	return nil;
end

function Resolvers.GetZoneWorldStateMapID()
	local getters = { rawget and rawget(_G, "GetRealZoneText") or nil, rawget and rawget(_G, "GetZoneText") or nil };
	for _, getter in ipairs(getters) do
		if type(getter) == "function" then
			local ok, zoneName = pcall(getter);
			local mapID = ok and Resolvers.GetWorldStateMapIDFromName(zoneName) or nil;
			if mapID then
				return mapID;
			end
		end
	end
	return nil;
end

Resolvers.areaPoiAllianceFactionIDs = Resolvers.areaPoiAllianceFactionIDs or {
	[469] = true,
	[730] = true,
	[890] = true,
};

Resolvers.areaPoiHordeFactionIDs = Resolvers.areaPoiHordeFactionIDs or {
	[67] = true,
	[729] = true,
	[889] = true,
};

Resolvers.battlegroundAreaPoiNodes = Resolvers.battlegroundAreaPoiNodes or {
	[529] = {
		{ key = "farm", patterns = { "farm" } },
		{ key = "blacksmith", patterns = { "blacksmith" } },
		{ key = "lumberMill", patterns = { "lumber mill" } },
		{ key = "goldMine", patterns = { "gold mine" } },
		{ key = "stables", patterns = { "stables" } },
	},
	[566] = {
		{ key = "mageTower", patterns = { "mage tower" } },
		{ key = "draeneiRuins", patterns = { "draenei ruins" } },
		{ key = "felReaverRuins", patterns = { "fel reaver ruins" } },
		{ key = "bloodElfTower", patterns = { "blood elf tower" } },
	},
};

-- Alterac Valley area POI id -> { owner world state, owner (1 Alliance, 2 Horde, 0 NPC, false unknown) }.
Resolvers.alteracAreaPoiWorldStates = Resolvers.alteracAreaPoiWorldStates or {
	[1099] = { 801, 1 }, [1383] = { 801, 2 }, [1384] = { 801, 0 },
	[1358] = { 804, 1 }, [1102] = { 804, 2 }, [1359] = { 804, 0 },
	[1249] = { 1181, 1 }, [1355] = { 1181, 2 }, [1356] = { 1181, false }, [1357] = { 1181, false },
	[1250] = { 1182, 1 }, [1352] = { 1182, 2 }, [1353] = { 1182, false }, [1354] = { 1182, false },
	[1251] = { 1183, 1 }, [1380] = { 1183, 2 }, [1381] = { 1183, false }, [1382] = { 1183, false },
	[1347] = { 1184, 1 }, [1389] = { 1184, 2 }, [1390] = { 1184, false }, [1391] = { 1184, false },
	[1527] = { 1185, 2 }, [1528] = { 1185, 1 }, [1529] = { 1185, false }, [1530] = { 1185, false },
	[1255] = { 1186, 2 }, [1362] = { 1186, 1 }, [1363] = { 1186, false }, [1364] = { 1186, false },
	[1252] = { 1187, 2 }, [1377] = { 1187, 1 }, [1378] = { 1187, false }, [1379] = { 1187, false },
	[1254] = { 1188, 2 }, [1405] = { 1188, 1 }, [1406] = { 1188, false }, [1407] = { 1188, false },
};

function Resolvers.RecordAlteracAreaPoiState(areaPoiID, owners)
	if Private.IsSecret(areaPoiID) then
		return;
	end
	local entry = Resolvers.alteracAreaPoiWorldStates[areaPoiID];
	if not entry then
		return;
	end
	local worldStateID, owner = entry[1], entry[2];
	if owners[worldStateID] == nil then
		owners[worldStateID] = owner;
	elseif owners[worldStateID] ~= owner then
		owners[worldStateID] = false;
	end
end

function Resolvers.GetWorldStateScanUiMapID(ctx)
	if type(ctx) == "table" and not Private.IsSecret(ctx.uiMapID) and ctx.uiMapID then
		return tonumber(ctx.uiMapID);
	end
	local mapID = Resolvers.GetWorldStateScanMapID(ctx);
	local ok, uiMapID = pcall(GetCurrentZoneAreaID);
	if ok and uiMapID then
		if Resolvers.worldStateUiMapToInstanceID[uiMapID] then
			return uiMapID;
		elseif Resolvers.worldStateInstanceToUiMapID[uiMapID] then
			return Resolvers.worldStateInstanceToUiMapID[uiMapID];
		end
	end
	return (mapID and Resolvers.worldStateInstanceToUiMapID and Resolvers.worldStateInstanceToUiMapID[mapID]) or mapID;
end

function Resolvers.GetAreaPoiText(poiInfo)
	if type(poiInfo) ~= "table" then
		return "";
	end
	return Resolvers.LocaleLower(tostring(poiInfo.name or "") .. " " .. tostring(poiInfo.description or "") .. " " .. tostring(poiInfo.atlasName or ""));
end

function Resolvers.GetAreaPoiLocalizedText(poiInfo)
	if type(poiInfo) ~= "table" then
		return "";
	end
	return Resolvers.LocaleLower(tostring(poiInfo.name or "") .. " " .. tostring(poiInfo.description or ""));
end

function Resolvers.GetAreaPoiStableText(poiInfo)
	if type(poiInfo) ~= "table" then
		return "";
	end
	return Resolvers.LocaleLower(tostring(poiInfo.atlasName or "") .. " " .. tostring(poiInfo.textureKit or "") .. " " .. tostring(poiInfo.icon or ""));
end

function Resolvers.GetAreaPoiOwner(poiInfo)
	if type(poiInfo) ~= "table" then
		return nil;
	end
	local factionID = tonumber(poiInfo.factionID);
	if factionID and Resolvers.areaPoiAllianceFactionIDs and Resolvers.areaPoiAllianceFactionIDs[factionID] then
		return "Alliance";
	elseif factionID and Resolvers.areaPoiHordeFactionIDs and Resolvers.areaPoiHordeFactionIDs[factionID] then
		return "Horde";
	end
	local faction = Resolvers.GetFactionFromStableAssetText(Resolvers.GetAreaPoiStableText(poiInfo)) or Resolvers.GetFactionFromLocalizedText(Resolvers.GetAreaPoiLocalizedText(poiInfo));
	if faction then
		return faction;
	end
	local text = Resolvers.IsEnglishClientLocale() and Resolvers.GetAreaPoiText(poiInfo) or "";
	if text ~= "" and (string.find(text, "alliance controlled", 1, true) or string.find(text, "controlled by alliance", 1, true)) then
		return "Alliance";
	elseif text ~= "" and (string.find(text, "horde controlled", 1, true) or string.find(text, "controlled by horde", 1, true)) then
		return "Horde";
	end
	local hasAlliance = text ~= "" and string.find(text, "alliance", 1, true) ~= nil;
	local hasHorde = text ~= "" and string.find(text, "horde", 1, true) ~= nil;
	if hasAlliance and not hasHorde then
		return "Alliance";
	elseif hasHorde and not hasAlliance then
		return "Horde";
	end
	return nil;
end

function Resolvers.IsAreaPoiContested(poiInfo)
	if type(poiInfo) == "table" and (poiInfo.isContested == true or poiInfo.isUnderAttack == true or poiInfo.isNeutral == true) then
		return true;
	end
	local text = Resolvers.GetAreaPoiStableText(poiInfo);
	if Resolvers.IsEnglishClientLocale() then
		text = text .. " " .. Resolvers.GetAreaPoiText(poiInfo);
	end
	return string.find(text, "conflict", 1, true) ~= nil
		or string.find(text, "contested", 1, true) ~= nil
		or string.find(text, "assault", 1, true) ~= nil
		or string.find(text, "neutral", 1, true) ~= nil;
end

function Resolvers.GetAreaPoiNodeKey(mapID, poiInfo)
	local nodes = Resolvers.battlegroundAreaPoiNodes and Resolvers.battlegroundAreaPoiNodes[mapID];
	if type(nodes) ~= "table" then
		return nil;
	end
	local text = Resolvers.GetAreaPoiStableText(poiInfo);
	if Resolvers.IsEnglishClientLocale() then
		text = text .. " " .. Resolvers.GetAreaPoiText(poiInfo);
	end
	for _, node in ipairs(nodes) do
		for _, pattern in ipairs(node.patterns) do
			if string.find(text, pattern, 1, true) then
				return node.key;
			end
		end
	end
	return nil;
end

function Resolvers.RecordAreaPoiDebugInfo(mapID, uiMapID, areaPoiID, poiInfo, owner, contested)
	if not Private.state or type(Private.state.areaPoiWorldStateInfos) ~= "table" or type(poiInfo) ~= "table" then
		return;
	end
	local infos = Private.state.areaPoiWorldStateInfos;
	if #infos >= 40 then
		return;
	end
	infos[#infos + 1] = {
		areaPoiID = areaPoiID,
		mapID = mapID,
		uiMapID = uiMapID,
		name = poiInfo.name,
		description = poiInfo.description,
		atlasName = poiInfo.atlasName,
		factionID = poiInfo.factionID,
		owner = owner,
		contested = contested == true,
	};
end

function Resolvers.ApplyAreaPoiNodeOwners(mapID, nodeOwners, expressions, values)
	if type(nodeOwners) ~= "table" then
		return;
	end
	local allianceCount = 0;
	local hordeCount = 0;
	for _, owner in pairs(nodeOwners) do
		if owner == "Alliance" then
			allianceCount = allianceCount + 1;
		elseif owner == "Horde" then
			hordeCount = hordeCount + 1;
		end
	end
	if mapID == 529 then
		if allianceCount == 5 or hordeCount == 5 then
			expressions[5717] = true;
		end
		if allianceCount == 5 then values[1779] = 5; end
		if hordeCount == 5 then values[1778] = 5; end
	elseif mapID == 566 then
		if allianceCount == 4 or hordeCount == 4 then
			expressions[5719] = true;
		end
		if allianceCount == 4 then values[2752] = 4; end
		if hordeCount == 4 then values[2753] = 4; end
	end
end

function Resolvers.RecordBattlefieldAreaPoiScan(mapID, expressions, values)
	local areaPoi = rawget and rawget(_G, "C_AreaPoiInfo") or nil;
	if type(areaPoi) ~= "table" or type(areaPoi.GetAreaPOIForMap) ~= "function" or type(areaPoi.GetAreaPOIInfo) ~= "function" then
		return;
	end
	local uiMapID = Resolvers.GetWorldStateScanUiMapID({ mapID = mapID });
	if not uiMapID then
		return;
	end
	mapID = Resolvers.ResolveWorldStateMapID(mapID) or Resolvers.ResolveWorldStateMapID(uiMapID);
	if not mapID then
		return;
	end
	if Private.state then
		Private.state.lastWorldStateScanMapID = mapID;
	end
	local ok, areaPoiIDs = pcall(areaPoi.GetAreaPOIForMap, uiMapID);
	if not ok or type(areaPoiIDs) ~= "table" then
		return;
	end
	local nodeOwners = {};
	local alteracOwners = mapID == 30 and {} or nil;
	for _, areaPoiID in ipairs(areaPoiIDs) do
		if alteracOwners then
			Resolvers.RecordAlteracAreaPoiState(areaPoiID, alteracOwners);
		end
		local infoOK, poiInfo = pcall(areaPoi.GetAreaPOIInfo, uiMapID, areaPoiID);
		if infoOK and type(poiInfo) == "table" then
			local owner = Resolvers.GetAreaPoiOwner(poiInfo);
			local contested = Resolvers.IsAreaPoiContested(poiInfo);
			Resolvers.RecordAreaPoiDebugInfo(mapID, uiMapID, areaPoiID, poiInfo, owner, contested);
			Resolvers.RecordWorldStateInfoStrings(poiInfo, mapID, expressions, values);
			local nodeKey = owner and not contested and Resolvers.GetAreaPoiNodeKey(mapID, poiInfo) or nil;
			if nodeKey and nodeOwners[nodeKey] == nil then
				nodeOwners[nodeKey] = owner;
			elseif nodeKey and nodeOwners[nodeKey] ~= owner then
				nodeOwners[nodeKey] = false;
			end
		end
	end
	Resolvers.ApplyAreaPoiNodeOwners(mapID, nodeOwners, expressions, values);
	for worldStateID, owner in pairs(alteracOwners or {}) do
		if owner ~= false then
			values[worldStateID] = owner;
		end
	end
	return mapID;
end

function Resolvers.NormalizeWorldStateUIInfo(state, third, fourth, fifth, sixth, seventh)
	if type(third) == "string" then
		return state, third, fourth, sixth;
	end
	return state, fourth, fifth, seventh;
end

function Resolvers.GetBattlegroundMessageState(mapID)
	if not mapID then
		return nil;
	end
	Private.state = Private.state or {};
	Private.state.battlegroundMessageStatesByMap = Private.state.battlegroundMessageStatesByMap or {};
	local byMap = Private.state.battlegroundMessageStatesByMap;
	byMap[mapID] = byMap[mapID] or {};
	return byMap[mapID];
end

function Resolvers.GlobalNameMatchesAnyToken(globalName, tokens)
	if type(globalName) ~= "string" or type(tokens) ~= "table" then
		return false;
	end
	local upperName = string.upper(globalName);
	for _, token in ipairs(tokens) do
		if string.find(upperName, token, 1, true) then
			return true;
		end
	end
	return false;
end

function Resolvers.GetBattlegroundFlagMessagePatterns(action)
	Resolvers.battlegroundFlagMessagePatterns = Resolvers.battlegroundFlagMessagePatterns or {};
	if Resolvers.battlegroundFlagMessagePatterns[action] then
		return Resolvers.battlegroundFlagMessagePatterns[action];
	end
	local actionTokens = {
		captured = { "CAPTURE" },
		pickedUp = { "PICK", "TAKEN" },
		returned = { "RETURN" },
		dropped = { "DROP" },
	};
	local patterns = {};
	for globalName, globalValue in pairs(_G) do
		if type(globalName) == "string" and type(globalValue) == "string" then
			local upperName = string.upper(globalName);
			if string.find(upperName, "FLAG", 1, true) and Resolvers.GlobalNameMatchesAnyToken(upperName, actionTokens[action]) then
				local pattern = Resolvers.FormatStringToPattern(globalValue);
				if pattern then
					patterns[#patterns + 1] = pattern;
				end
			end
		end
	end
	Resolvers.battlegroundFlagMessagePatterns[action] = patterns;
	return patterns;
end

function Resolvers.MessageMatchesBattlegroundFlagAction(message, action)
	for _, pattern in ipairs(Resolvers.GetBattlegroundFlagMessagePatterns(action)) do
		if string.match(message, pattern) then
			return true;
		end
	end
	return false;
end

function Resolvers.ApplyBattlegroundMessageState(mapID, expressions, values)
	if mapID ~= 489 or not Private.state or type(Private.state.battlegroundMessageStatesByMap) ~= "table" then
		return;
	end
	local state = Private.state.battlegroundMessageStatesByMap[mapID];
	if type(state) ~= "table" then
		return;
	end
	if values[1581] == nil and state.hordeCaptures ~= nil then
		values[1581] = state.hordeCaptures;
	end
	if values[1582] == nil and state.allianceCaptures ~= nil then
		values[1582] = state.allianceCaptures;
	end
end

function Resolvers.IsWarsongFlagAtBase(ctx, flagFaction)
	local mapID = Resolvers.GetWorldStateScanMapID(ctx);
	if mapID ~= 489 or not Private.state or type(Private.state.battlegroundMessageStatesByMap) ~= "table" then
		return nil;
	end
	local state = Private.state.battlegroundMessageStatesByMap[mapID];
	if type(state) ~= "table" then
		return nil;
	end
	if flagFaction == "Alliance" and state.allianceFlagAtBase ~= nil then
		return state.allianceFlagAtBase == true;
	elseif flagFaction == "Horde" and state.hordeFlagAtBase ~= nil then
		return state.hordeFlagAtBase == true;
	end
	return nil;
end

function Resolvers.RecordBattlegroundWorldStateMessage(message)
	if Private.IsSecret(message) or type(message) ~= "string" or message == "" then
		return false;
	end
	local mapID = Resolvers.GetWorldStateScanMapID();
	if mapID ~= 489 then
		return false;
	end
	local state = Resolvers.GetBattlegroundMessageState(mapID);
	if not state then
		return false;
	end
	local flagFaction = Resolvers.GetFactionFromLocalizedText(message) or (Resolvers.IsEnglishClientLocale() and Resolvers.GetFactionFromStableAssetText(message) or nil);
	if not flagFaction then
		return false;
	end

	state.lastMessage = message;
	if Resolvers.MessageMatchesBattlegroundFlagAction(message, "captured") then
		if flagFaction == "Alliance" then
			state.hordeCaptures = (tonumber(state.hordeCaptures) or 0) + 1;
		else
			state.allianceCaptures = (tonumber(state.allianceCaptures) or 0) + 1;
		end
		state.allianceFlagCarrier = nil;
		state.hordeFlagCarrier = nil;
		state.allianceFlagAtBase = true;
		state.hordeFlagAtBase = true;
	elseif Resolvers.MessageMatchesBattlegroundFlagAction(message, "pickedUp") then
		if flagFaction == "Alliance" then
			state.allianceFlagCarrier = true;
			state.allianceFlagAtBase = false;
		else
			state.hordeFlagCarrier = true;
			state.hordeFlagAtBase = false;
		end
	elseif Resolvers.MessageMatchesBattlegroundFlagAction(message, "returned") then
		if flagFaction == "Alliance" then
			state.allianceFlagCarrier = nil;
			state.allianceFlagAtBase = true;
		else
			state.hordeFlagCarrier = nil;
			state.hordeFlagAtBase = true;
		end
	elseif Resolvers.MessageMatchesBattlegroundFlagAction(message, "dropped") then
		if flagFaction == "Alliance" then
			state.allianceFlagCarrier = nil;
			state.allianceFlagAtBase = false;
		else
			state.hordeFlagCarrier = nil;
			state.hordeFlagAtBase = false;
		end
	else
		return false;
	end
	return true;
end

function Resolvers.RecordBattlefieldFlagPositionScan(mapID)
	if mapID ~= 489 then
		return;
	end
	local countGetter = rawget and rawget(_G, "GetNumBattlefieldFlagPositions") or nil;
	local positionGetter = rawget and rawget(_G, "GetBattlefieldFlagPosition") or nil;
	if type(countGetter) ~= "function" or type(positionGetter) ~= "function" then
		return;
	end
	local ok, count = pcall(countGetter);
	if not ok or type(count) ~= "number" or count <= 0 then
		return;
	end
	local state = Resolvers.GetBattlegroundMessageState(mapID);
	if not state then
		return;
	end
	state.flagPositions = {};
	state.allianceFlagPosition = nil;
	state.hordeFlagPosition = nil;
	for flagIndex = 1, count do
		local positionOK, x, y, texture = pcall(positionGetter, flagIndex);
		if positionOK and x and y then
			local position = { x = tonumber(x), y = tonumber(y), texture = texture };
			state.flagPositions[#state.flagPositions + 1] = position;
			local textureText = string.lower(tostring(texture or ""));
			if string.find(textureText, "alliance", 1, true) then
				state.allianceFlagPosition = position;
				state.allianceFlagAtBase = false;
			elseif string.find(textureText, "horde", 1, true) then
				state.hordeFlagPosition = position;
				state.hordeFlagAtBase = false;
			end
		end
	end
	if state.allianceFlagPosition == nil and state.allianceFlagAtBase ~= false then
		state.allianceFlagAtBase = true;
	end
	if state.hordeFlagPosition == nil and state.hordeFlagAtBase ~= false then
		state.hordeFlagAtBase = true;
	end
end

function Resolvers.FinalizeWorldStateScanCache(mapID, expressions, values)
	Resolvers.ApplyBattlegroundMessageState(mapID, expressions, values);
	Resolvers.ApplyArathiScoreHistory(mapID, expressions, values);
	if mapID == 489 and values[1581] ~= nil and values[1582] ~= nil then
		local difference = math.abs((tonumber(values[1581]) or 0) - (tonumber(values[1582]) or 0));
		if difference == 3 then
			expressions[5718] = true;
		end
	end
end

-- Cheap check for whether the player is somewhere world-state/area-POI criteria
-- could actually apply (battlegrounds, arenas, or a zone that exposes a
-- world-state UI). Used to skip the relatively expensive area-POI sweep and a
-- full criteria refresh on high-frequency open-world events like
-- AREA_POIS_UPDATED, which fire on ordinary subzone changes and were a source of
-- leveling-zone stutter. Attached to Resolvers to stay under Lua 5.1's local
-- limit in this file.
function Resolvers.HasActiveWorldStateContext()
	local ok, _, instanceType = pcall(GetInstanceInfo);
	if ok and not Private.IsSecret(instanceType) and (instanceType == "pvp" or instanceType == "arena") then
		return true;
	end
	if type(GetNumWorldStateUI) == "function" then
		local count = GetNumWorldStateUI();
		if count and count > 0 then
			return true;
		end
	end
	if Resolvers.GetActiveBattlefieldMapID and Resolvers.GetActiveBattlefieldMapID() then
		return true;
	end
	return false;
end

function Resolvers.RecordWorldStateScan()
	local mapID = Resolvers.GetWorldStateScanMapID();
	if mapID and Private.state then
		Private.state.lastWorldStateScanMapID = mapID;
	end
	local values, expressions = Resolvers.PrepareWorldStateScanCache(mapID);
	if type(GetNumWorldStateUI) == "function" and type(GetWorldStateUIInfo) == "function" then
		local count = GetNumWorldStateUI();
		if count and count > 0 then
			for i = 1, count do
				local _, state, third, fourth, fifth, sixth, seventh = GetWorldStateUIInfo(i);
				local text, icon, tooltip;
				state, text, icon, tooltip = Resolvers.NormalizeWorldStateUIInfo(state, third, fourth, fifth, sixth, seventh);
				Resolvers.RecordKnownWorldStateText(text, mapID, expressions, values, icon, tooltip);
				local value = tonumber(state) or tonumber(text);
				if value then
					values[i] = value;
				end
			end
		end
	end
	Resolvers.RecordUIWidgetWorldStateScan(mapID, expressions, values);
	mapID = Resolvers.RecordBattlefieldAreaPoiScan(mapID, expressions, values) or mapID;
	Resolvers.RecordBattlefieldFlagPositionScan(mapID);
	Resolvers.FinalizeWorldStateScanCache(mapID, expressions, values);
end
local recentUsedItems = {};
local itemUseRefreshPending = false;

local function GetItemUseCriteriaItems()
	if Resolvers.itemUseCriteriaItems then
		return Resolvers.itemUseCriteriaItems;
	end

	local items = {};
	for _, criteria in pairs(CRITERIA_DATA) do
		if Resolvers.IsClientRecordableCriteria(criteria) and criteria.type == CRITERIA_TYPE.USE_ITEM and criteria.asset and criteria.asset ~= 0 then
			items[criteria.asset] = true;
		end
	end
	Resolvers.itemUseCriteriaItems = items;
	return items;
end

local function ExtractItemIDFromLink(itemLink)
	if type(itemLink) ~= "string" then
		return nil;
	end

	return tonumber(string.match(itemLink, "item:(%d+)"));
end

local function ExtractItemIDFromItemInfo(itemInfo)
	if type(itemInfo) == "number" then
		return itemInfo;
	end
	if type(itemInfo) ~= "string" then
		return nil;
	end

	local numericItemID = tonumber(itemInfo);
	if numericItemID then
		return numericItemID;
	end

	local linkedItemID = ExtractItemIDFromLink(itemInfo);
	if linkedItemID then
		return linkedItemID;
	end

	local ok, itemID = pcall(C_Item.GetItemInfoInstant, itemInfo);
	if ok and itemID then
		return itemID;
	end
	ok, itemID = pcall(API.GetItemInfoInstant, itemInfo);
	if ok and itemID then
		return itemID;
	end

	local itemLink;
	local linkOK, result = pcall(function()
		return select(2, C_Item.GetItemInfo(itemInfo));
	end);
	if linkOK then
		itemLink = result;
	end
	if not itemLink then
		linkOK, result = pcall(function()
			return select(2, API.GetItemInfo(itemInfo));
		end);
		if linkOK then
			itemLink = result;
		end
	end

	return ExtractItemIDFromLink(itemLink);
end

local function GetProgressCharacterName()
	return UnitName("player");
end

local function ScheduleItemUseCriteriaRefresh()
	if itemUseRefreshPending then
		return;
	end

	itemUseRefreshPending = true;
	local refresh = function()
		itemUseRefreshPending = false;
		if Achievements.RefreshCriteriaAchievements then
			Achievements.RefreshCriteriaAchievements(true);
		end
	end;

	C_Timer.After(0, refresh);
end

local function RecordUsedItemID(itemID)
	if Private.IsSecret(itemID) then return false; end
	itemID = tonumber(itemID);
	if not itemID or itemID == 0 or not GetItemUseCriteriaItems()[itemID] then
		return false;
	end

	local now = GetTime();
	if recentUsedItems[itemID] and now and now - recentUsedItems[itemID] < 0.2 then
		return false;
	end
	recentUsedItems[itemID] = now or 0;

	Resolvers.RecordCriteriaStart(CRITERIA_START_EVENT.USE_ITEM, itemID);
	Resolvers.IncrementCriteriaAssetProgress(CRITERIA_TYPE.USE_ITEM, itemID, 1, nil, GetProgressCharacterName());
	RecordCriteriaEvent(CRITERIA_TYPE.USE_ITEM, itemID, { itemID = itemID }, "use-item-" .. tostring(itemID));
	Resolvers.ScheduleCriteriaTypesRefresh(Resolvers.MarkCriteriaRefreshType(nil, CRITERIA_TYPE.USE_ITEM), true, 0.15, "use-item");
	return true;
end

-- Wago/Blizzard environmental damage subtype -> Criteria asset mapping for type 26.
local ENVIRONMENTAL_TYPE_TO_ASSET = {
	FATIGUE = 0,
	DROWNING = 1,
	FALLING = 2,
	LAVA = 3,
	SLIME = 4,
	FIRE = 5,
};
local lastEnvironmentalDamageType = nil;
local lastEnvironmentalDamageAt = 0;
local ENVIRONMENTAL_DAMAGE_DEATH_WINDOW = 5; -- seconds

function Resolvers.RecordEnvironmentalDamage(environmentalType)
	if Private.IsSecret(environmentalType) or type(environmentalType) ~= "string" then return false; end
	environmentalType = string.upper(environmentalType);
	if not ENVIRONMENTAL_TYPE_TO_ASSET[environmentalType] then
		return false;
	end
	lastEnvironmentalDamageType = environmentalType;
	lastEnvironmentalDamageAt = GetTime();
	return true;
end

function Resolvers.PlayerIsDruidCatForm()
	local _, classFile = UnitClass("player");
	return classFile == "DRUID" and Resolvers.PlayerHasAuraSpell(768) == true;
end

function Resolvers.RecordSurvivedFallDamage(damageAmount)
	damageAmount = tonumber(damageAmount) or 0;
	if damageAmount <= 0 or not UnitHealthMax then
		return false;
	end

	local maxHealth = tonumber(UnitHealthMax("player")) or 0;
	if maxHealth <= 0 then
		return false;
	end

	local requiredDamage = maxHealth * 0.95;
	if Resolvers.PlayerIsDruidCatForm() then
		requiredDamage = requiredDamage * 0.83;
	end
	if damageAmount < requiredDamage then
		return false;
	end

	Private.state = Private.state or {};
	local now = Resolvers.GetNow();
	if Private.state.lastSurvivedFallDamageAt and (now - Private.state.lastSurvivedFallDamageAt) < 2 then
		return false;
	end
	Private.state.lastSurvivedFallDamageAt = now;

	local recordIfAlive = function()
		if UnitIsDeadOrGhost("player") then
			return;
		end

		local recorded = false;
		for _, criteria in pairs(CRITERIA_DATA) do
			if criteria.type == CRITERIA_TYPE.MAX_DISTANCE_FALLEN_WITHOUT_DYING
				and Resolvers.IsClientRecordableCriteria(criteria)
				and Resolvers.CriteriaAttemptActive(criteria)
				and EvaluateCriteriaModifier(criteria, { fallDamage = damageAmount, maxHealth = maxHealth })
			then
				recorded = Resolvers.SetCriteriaProgress(criteria.id, 1, true, GetProgressCharacterName()) or recorded;
			end
		end
		if recorded then
			Resolvers.ScheduleCriteriaTypesRefresh(CRITERIA_TYPE.MAX_DISTANCE_FALLEN_WITHOUT_DYING, true, 0.15, "fall-damage");
		end
	end;

	C_Timer.After(0.2, recordIfAlive);
	return true;
end

local function RecordPlayerDeath(instanceInfo)
	local characterName = GetProgressCharacterName();
	Private.state = Private.state or {};
	local recentPlayerDamage = Private.state.lastPlayerDamagePlayer;
	local recentPlayerDamageValid = recentPlayerDamage and (Resolvers.GetNow() - (recentPlayerDamage.at or 0)) <= 10;
	local deathContext = {};
	deathContext.targetIsEnemy = false;
	local arenaContext = Resolvers.GetActiveArenaContext and Resolvers.GetActiveArenaContext() or nil;
	if arenaContext then
		for key, value in pairs(arenaContext) do
			deathContext[key] = value;
		end
	end
	if recentPlayerDamageValid then
		deathContext.targetIsPlayer = true;
		-- The combat log destination is the victim. Check the attacker's reaction instead.
		deathContext.targetIsEnemy = recentPlayerDamage.sourceIsEnemy == true;
		deathContext.sourceGUID = recentPlayerDamage.sourceGUID;
		deathContext.sourceFlags = recentPlayerDamage.sourceFlags;
		deathContext.destGUID = recentPlayerDamage.destGUID;
	end

	Resolvers.RecordCriteriaFail(CRITERIA_FAIL_EVENT.DEATH, 0);
	if Resolvers.RecordSoulOfIronNaxxRaidDeath then
		Resolvers.RecordSoulOfIronNaxxRaidDeath();
	end

	-- Type 17 DIE_ANYWHERE: global counter regardless of zone.
	Resolvers.IncrementCriteriaAssetProgress(CRITERIA_TYPE.DIE_ANYWHERE, 0, 1, nil, characterName);
	RecordCriteriaEvent(CRITERIA_TYPE.DIE_ANYWHERE, 0, deathContext, "death-anywhere");
	Resolvers.RecordPlayerKilledByCreature();
	if recentPlayerDamageValid then
		Resolvers.RecordCriteriaProgress(CRITERIA_TYPE.DIE_TO_PLAYER, 0, 1, deathContext, "death-player");
	end
	Private.state.lastPlayerDamagePlayer = nil;

	-- Type 26 DIE_TO_ENVIRONMENTAL_DAMAGE: only count if the player was hit by environmental
	-- damage in the recent past (the same fall/lava/etc. that triggered this death).
	if lastEnvironmentalDamageType then
		local now = GetTime();
		if now - lastEnvironmentalDamageAt <= ENVIRONMENTAL_DAMAGE_DEATH_WINDOW then
			local assetID = ENVIRONMENTAL_TYPE_TO_ASSET[lastEnvironmentalDamageType];
			if assetID then
				Resolvers.IncrementCriteriaAssetProgress(CRITERIA_TYPE.DIE_TO_ENVIRONMENTAL_DAMAGE, assetID, 1, nil, characterName);
				RecordCriteriaEvent(CRITERIA_TYPE.DIE_TO_ENVIRONMENTAL_DAMAGE, assetID, {}, "death-environmental-" .. tostring(assetID));
			end
		end
		lastEnvironmentalDamageType = nil;
		lastEnvironmentalDamageAt = 0;
	end

	instanceInfo = instanceInfo or { GetInstanceInfo() };
	local instanceType = not Private.IsSecret(instanceInfo[2]) and instanceInfo[2] or nil;
	local maxPlayers = not Private.IsSecret(instanceInfo[5]) and tonumber(instanceInfo[5]) or nil;
	local instanceMapID = not Private.IsSecret(instanceInfo[8]) and tonumber(instanceInfo[8]) or nil;

	if instanceMapID and instanceMapID ~= 0 then
		Resolvers.IncrementCriteriaAssetProgress(CRITERIA_TYPE.DIE_ON_MAP, instanceMapID, 1, nil, characterName);
		RecordCriteriaEvent(CRITERIA_TYPE.DIE_ON_MAP, instanceMapID, { mapID = instanceMapID, zoneAreaID = instanceMapID }, "death-map-" .. tostring(instanceMapID));
		Resolvers.RecordCriteriaFail(CRITERIA_FAIL_EVENT.DEATH, instanceMapID);
	end

	-- Type 18 DIE_IN_INSTANCE_WITH_MAX_PLAYERS: only count inside party/raid instances.
	if maxPlayers and maxPlayers > 0 and (instanceType == "party" or instanceType == "raid") then
		Resolvers.IncrementCriteriaAssetProgress(CRITERIA_TYPE.DIE_IN_INSTANCE_WITH_MAX_PLAYERS, maxPlayers, 1, nil, characterName);
		-- A delayed death recap may arrive after leaving the instance.
		RecordCriteriaEvent(CRITERIA_TYPE.DIE_IN_INSTANCE_WITH_MAX_PLAYERS, maxPlayers, {
			mapID = instanceMapID,
			zoneAreaID = instanceMapID,
			maxPlayers = maxPlayers,
			difficultyID = not Private.IsSecret(instanceInfo[3]) and tonumber(instanceInfo[3]) or nil,
		}, "death-instance-" .. tostring(maxPlayers));
	end

	ScheduleItemUseCriteriaRefresh();
	return true;
end

local lastBattlegroundMapID = nil;
local recentBattlegroundWinMapID = nil;

-- A score or status event may be the first readable update after entering the world.
function Resolvers.GetBattlegroundScoreMap()
	local instanceType, mapID = Resolvers.GetKnownInstance();
	local waiting = Resolvers.pendingBattleInstance;
	if instanceType and (Resolvers.pendingBattleEntry or (waiting and Resolvers.IsOtherBattleInstance(waiting))) then
		Achievements.RecordBattlegroundParticipation(false, false, true);
	end
	if instanceType == "pvp" and lastBattlegroundMapID == mapID then return mapID; end
end

-- A replacement player may join long after the battle started.
function Resolvers.HasCarriedBattleWinner(battleState, winner)
	if battleState.carriedWinner == nil then return false; end
	if battleState.enteredAt and battleState.startedAt and GetServerTime() - battleState.enteredAt >= 60 then return false; end
	return Private.IsSecret(winner) or winner == battleState.carriedWinner;
end

local function RecordBattlegroundWin(matchComplete)
	local instanceMapID = Resolvers.GetBattlegroundScoreMap();
	if not instanceMapID then
		return false;
	end

	local battleState = Resolvers.GetBattleState();
	if tonumber(battleState.mapID) == instanceMapID then
		Resolvers.UpdateBattleStart(battleState);
		battleState.instance = battleState.instance or Resolvers.GetBattlefieldInstanceNumber();
	end

	if battleState.decided then return false; end
	local winner = GetBattlefieldWinner();
	if matchComplete then battleState.carriedWinner, battleState.pendingResult = nil, nil; end
	if Private.IsSecret(winner) then return false; end
	if Resolvers.HasCarriedBattleWinner(battleState, winner) then return false; end
	battleState.carriedWinner = nil;
	if winner ~= 0 and winner ~= 1 and winner ~= 2 then return false; end

	local playerFactionGroup = UnitFactionGroup("player");
	if Private.IsSecret(playerFactionGroup) or (playerFactionGroup ~= "Horde" and playerFactionGroup ~= "Alliance") then
		return false;
	end
	battleState.decided, battleState.pendingResult = true, nil;
	Resolvers.previousBattleResult = { mapID = instanceMapID, winner = winner, objectives = battleState.objectives };
	if winner ~= (playerFactionGroup == "Horde" and 0 or 1) then
		return false;
	end

	if recentBattlegroundWinMapID == instanceMapID then
		return false;
	end
	recentBattlegroundWinMapID = instanceMapID;
	local countedAt = tonumber(battleState.winAt);
	if tonumber(battleState.winMapID) == instanceMapID and (not countedAt or GetServerTime() - countedAt <= 600) then
		return false;
	end
	battleState.winMapID, battleState.winAt = instanceMapID, GetServerTime();

	Resolvers.IncrementCriteriaAssetProgress(CRITERIA_TYPE.WIN_BATTLEGROUND, instanceMapID, 1, nil, GetProgressCharacterName());
	RecordCriteriaEvent(CRITERIA_TYPE.WIN_BATTLEGROUND, instanceMapID, {
		mapID = instanceMapID,
		zoneAreaID = instanceMapID,
		sourceRaceID = GetPlayerRaceID(),
	}, "win-bg-" .. tostring(instanceMapID));
	ScheduleItemUseCriteriaRefresh();
	return true;
end

-- Build Lua match patterns from Blizzard's localized duel-result format strings.
-- The retreat string names the loser first in some clients, and newer clients
-- can use positional tokens (`%1$s`/`%2$s`), so keep capture roles with the pattern.
local function BuildDuelOutcomePattern(globalString, defaultRoles)
	if type(globalString) ~= "string" or globalString == "" then
		return nil;
	end
	local function EscapeLuaPatternText(text)
		return (text:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1"));
	end

	local parts = {};
	local roles = {};
	local cursor = 1;
	local sequentialIndex = 1;
	while cursor <= #globalString do
		local positionalStart, positionalEnd, position = globalString:find("%%(%d+)%$s", cursor);
		local simpleStart, simpleEnd = globalString:find("%%s", cursor);
		local tokenStart, tokenEnd, role;
		if positionalStart and (not simpleStart or positionalStart < simpleStart) then
			tokenStart = positionalStart;
			tokenEnd = positionalEnd;
			position = tonumber(position);
			role = position == 1 and "winner" or position == 2 and "loser" or defaultRoles[sequentialIndex];
		elseif simpleStart then
			tokenStart = simpleStart;
			tokenEnd = simpleEnd;
			role = defaultRoles[sequentialIndex];
		else
			parts[#parts + 1] = EscapeLuaPatternText(globalString:sub(cursor));
			break;
		end

		parts[#parts + 1] = EscapeLuaPatternText(globalString:sub(cursor, tokenStart - 1));
		parts[#parts + 1] = "(.+)";
		roles[#roles + 1] = role;
		cursor = tokenEnd + 1;
		sequentialIndex = sequentialIndex + 1;
	end

	if #roles < 2 then
		return nil;
	end

	return {
		pattern = "^" .. table.concat(parts) .. "$",
		roles = roles,
	};
end

local duelOutcomePatterns = nil;
local function GetDuelOutcomePatterns()
	if duelOutcomePatterns then
		return duelOutcomePatterns;
	end
	duelOutcomePatterns = {};
	local sources = {
		{ text = _G.DUEL_WINNER_KNOCKOUT or _G.ERR_DUEL_WINNER_KNOCKOUT_S or "%s has defeated %s in a duel", roles = { "winner", "loser" } },
		{ text = _G.DUEL_WINNER_RETREAT or _G.ERR_DUEL_WINNER_RETREAT_S or "%s has fled from %s in a duel", roles = { "loser", "winner" } },
	};
	for _, source in ipairs(sources) do
		local outcomePattern = BuildDuelOutcomePattern(source.text, source.roles);
		if outcomePattern then
			tinsert(duelOutcomePatterns, outcomePattern);
		end
	end
	return duelOutcomePatterns;
end

do
	local DUEL_RESULT_WINDOW = 5;
	local DUEL_OPPONENT_WINDOW = 3600;
	local duelState = {};

	local function NormalizeDuelName(name)
		if Private.IsSecret(name) or type(name) ~= "string" then
			return nil;
		end
		name = name:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "");
		name = name:match("^%s*(.-)%s*$");
		if Achievements.IS_FOREVER then
			return Private.NormaliseForeverName(name);
		end
		local base, realm = name:match("^([^%-]+)%-(.+)$");
		if realm then
			if Private.IsLocalRealm(realm) then return base; end
			return base .. "-" .. realm:gsub("[%s%-]", "");
		end
		return name ~= "" and name or nil;
	end

	-- Forever results may print first names only; Era/TBC names may carry a realm.
	local function SameDuelName(a, b)
		if type(a) ~= "string" or type(b) ~= "string" then
			return false;
		end
		if not Achievements.IS_FOREVER then return string.lower(a) == string.lower(b); end
		local first = string.lower(a):match("^(%S+)");
		return first ~= nil and first == string.lower(b):match("^(%S+)");
	end

	-- Saved as well, so a reload during the duel keeps the opponent.
	local function NoteDuelOpponent(name)
		duelState.pending, duelState.finished, duelState.creditedAt = nil, nil, nil;
		duelState.opponent, duelState.opponentAt = NormalizeDuelName(name), GetTime();
		AchievementsCharacterDB.duelOpponent = duelState.opponent and { name = duelState.opponent, at = GetServerTime() } or nil;
	end

	local function RestoreDuelOpponent()
		local saved = AchievementsCharacterDB.duelOpponent;
		local age = type(saved) == "table" and GetServerTime() - (tonumber(saved.at) or 0);
		if not duelState.opponent and age and age >= 0 and age <= DUEL_OPPONENT_WINDOW and type(saved.name) == "string" then
			duelState.opponent, duelState.opponentAt = saved.name, GetTime() - age;
		end
	end

	local function CreditDuelOutcome(criteriaType)
		duelState.finished, duelState.pending, duelState.creditedAt = nil, nil, GetTime();
		Resolvers.IncrementCriteriaAssetProgress(criteriaType, 0, 1, nil, GetProgressCharacterName());
		RecordCriteriaEvent(criteriaType, 0, {}, "duel-" .. tostring(criteriaType));
		ScheduleItemUseCriteriaRefresh();
		if Achievements.RefreshCriteriaAchievements then
			Achievements.RefreshCriteriaAchievements(true);
		end
		return true;
	end

	function Resolvers.RecordDuelRequested(name)
		NoteDuelOpponent(name);
	end

	function Resolvers.RecordDuelStarted(target)
		if Private.IsSecret(target) then
			return;
		end
		local unit = (target == nil or target == "") and "target" or target;
		if type(unit) ~= "string" then
			return;
		end
		if UnitExists(unit) then
			local isPlayer = UnitIsPlayer(unit);
			if not Private.IsSecret(isPlayer) and isPlayer then
				if Achievements.IS_FOREVER then
					NoteDuelOpponent(Private.UnitFullName(unit));
				else
					local name, realm = UnitName(unit);
					if Private.IsSecret(name) or Private.IsSecret(realm) or not name then return; end
					NoteDuelOpponent(realm and realm ~= "" and name .. "-" .. realm or name);
				end
			end
		elseif unit == target then
			NoteDuelOpponent(target);
		end
	end

	-- DUEL_FINISHED reaches only the two duelists, on a result, a forfeit or a cancelled request.
	function Resolvers.RecordDuelFinished()
		RestoreDuelOpponent();
		AchievementsCharacterDB.duelOpponent = nil;
		local now = GetTime();
		local opponent = duelState.opponent and now - duelState.opponentAt <= DUEL_OPPONENT_WINDOW and duelState.opponent or nil;
		local pending, creditedAt = duelState.pending, duelState.creditedAt;
		duelState.opponent, duelState.pending = nil, nil;
		if creditedAt and now - creditedAt <= DUEL_RESULT_WINDOW then
			return false;
		end
		if pending and now - pending.at <= DUEL_RESULT_WINDOW and (not opponent or SameDuelName(opponent, pending.other)) then
			return CreditDuelOutcome(pending.criteriaType);
		end
		duelState.finished = { at = now, opponent = opponent };
		return false;
	end

	function Resolvers.RecordDuelOutcomeFromSystemMessage(message)
		if Private.IsSecret(message) or type(message) ~= "string" or message == "" then
			return false;
		end
		-- A full-name result can arrive on both sides of DUEL_FINISHED.
		if duelState.creditedAt and GetTime() - duelState.creditedAt <= DUEL_RESULT_WINDOW then
			return false;
		end
		RestoreDuelOpponent();
		for _, outcomePattern in ipairs(GetDuelOutcomePatterns()) do
			local captures = { message:match(outcomePattern.pattern) };
			if captures[1] and captures[2] then
				local winner, loser;
				for index, role in ipairs(outcomePattern.roles) do
					if role == "winner" then
						winner = NormalizeDuelName(captures[index]);
					elseif role == "loser" then
						loser = NormalizeDuelName(captures[index]);
					end
				end

				local wins, losses;
				if Achievements.IS_FOREVER then
					-- Your full name counts at once; your bare first name only when neither printed name has a surname.
					if Private.IsSelfName(winner) or Private.IsSelfName(loser) then
						return CreditDuelOutcome(Private.IsSelfName(winner) and CRITERIA_TYPE.WIN_DUEL or CRITERIA_TYPE.LOSE_DUEL);
					end
					local bare = not tostring(winner):find(" ", 1, true) and not tostring(loser):find(" ", 1, true);
					wins = bare and Private.IsSelfName(winner, true);
					losses = bare and Private.IsSelfName(loser, true);
				else
					wins, losses = Private.IsSelfName(winner), Private.IsSelfName(loser);
				end
				if wins == losses then
					return false;
				end
				local criteriaType = wins and CRITERIA_TYPE.WIN_DUEL or CRITERIA_TYPE.LOSE_DUEL;
				local other = wins and loser or winner;
				local finished = duelState.finished;
				if finished and GetTime() - finished.at <= DUEL_RESULT_WINDOW then
					if finished.opponent and not SameDuelName(finished.opponent, other) then
						return false;
					end
					return CreditDuelOutcome(criteriaType);
				end
				if duelState.opponent and GetTime() - duelState.opponentAt <= DUEL_OPPONENT_WINDOW and not SameDuelName(duelState.opponent, other) then
					return false;
				end
				duelState.pending = { criteriaType = criteriaType, at = GetTime(), other = other };
				return false;
			end
		end
		return false;
	end
end

local function RecordBattlegroundParticipation(isReloadingUi, isInitialLogin, retryInstance)
	local instanceType, instanceMapID = Resolvers.GetKnownInstance();
	if not instanceType then
		Resolvers.pendingBattleEntry = Resolvers.pendingBattleEntry or { reload = isReloadingUi, login = isInitialLogin };
		return false;
	end
	local pending = Resolvers.pendingBattleEntry;
	Resolvers.pendingBattleEntry = nil;
	if pending then
		isReloadingUi, isInitialLogin = pending.reload, pending.login;
	end

	if instanceType ~= "pvp" then
		if lastBattlegroundMapID then
			if not (AchievementsCharacterDB.battleState and AchievementsCharacterDB.battleState.decided) then
				Resolvers.previousBattleResult = nil;
			end
			Resolvers.RecordCriteriaFail(CRITERIA_FAIL_EVENT.LEAVE_BATTLEGROUND, lastBattlegroundMapID);
		end
		lastBattlegroundMapID = nil;
		recentBattlegroundWinMapID = nil;
		Resolvers.pendingBattleEntryTime, Resolvers.pendingBattleInstance = nil, nil;
		AchievementsCharacterDB.battleState = nil;
		return false;
	end

	if Resolvers.previousBattleResult and Resolvers.previousBattleResult.mapID ~= instanceMapID then
		Resolvers.previousBattleResult = nil;
	end
	-- A reload, a reconnect or a same-map loading screen stays in the same battle: failed attempts stay closed.
	local battleState = Resolvers.GetBattleState();
	-- The queue may keep the old instance number through the first score update.
	local waiting = retryInstance and Resolvers.pendingBattleInstance;
	Resolvers.pendingBattleInstance = nil;
	local previous = waiting and waiting.instance or battleState.instance;
	if previous and battleState.mapID == instanceMapID then
		local instance = Resolvers.GetBattlefieldInstanceNumber();
		if not instance or instance == previous then
			Resolvers.pendingBattleInstance = waiting or { instance = battleState.instance, resume = isReloadingUi or isInitialLogin };
		elseif waiting then
			battleState.instance = waiting.instance;
			if waiting.resume then
				lastBattlegroundMapID, recentBattlegroundWinMapID, isInitialLogin = nil, nil, true;
			end
		end
	end
	local retryClock = pending and pending.clockMap == instanceMapID;
	if not retryClock and (lastBattlegroundMapID == instanceMapID or (not lastBattlegroundMapID and isInitialLogin and not isReloadingUi))
		and tonumber(battleState.mapID) == instanceMapID and battleState.startedAt and battleState.objectives
		and not battleState.decided and battleState.carriedWinner == nil and not Resolvers.IsOtherBattleInstance(battleState)
		and not Resolvers.GetBattleStartedAt() then
		local winner = GetBattlefieldWinner();
		if Private.IsSecret(winner) or winner == nil then
			-- Wait one update for the clock before discarding the previous objectives.
			Resolvers.pendingBattleEntry = { login = isInitialLogin, clockMap = instanceMapID };
			return false;
		end
	end
	if not lastBattlegroundMapID and (isReloadingUi or isInitialLogin) then
		local winner = GetBattlefieldWinner();
		local changedInstance = Resolvers.IsOtherBattleInstance(battleState);
		local sameBattle = isReloadingUi and not changedInstance and tonumber(battleState.mapID) == instanceMapID
			or Resolvers.IsSameBattle(battleState, instanceMapID);
		if sameBattle and battleState.decided and not Private.IsSecret(winner) and winner ~= nil then
			Resolvers.previousBattleResult = { mapID = instanceMapID, winner = winner, objectives = battleState.objectives };
		end
		if not sameBattle then
			if tonumber(battleState.mapID) ~= instanceMapID or Resolvers.IsNewBattle(battleState, instanceMapID) then
				battleState.decided, battleState.winMapID, battleState.winAt, battleState.carriedWinner = nil, nil, nil, nil;
			end
			if changedInstance and not Private.IsSecret(winner) and winner ~= nil then
				-- A reconnect needs a visible change before treating the winner as fresh.
				battleState.carriedWinner, battleState.enteredAt = winner, nil;
			end
			if not isReloadingUi or changedInstance then
				Resolvers.ResetBattleScopedCriteria(instanceMapID);
			end
			battleState.mapID, battleState.startedAt = instanceMapID, Resolvers.GetBattleStartedAt();
		end
		battleState.instance = sameBattle and battleState.instance or Resolvers.GetBattlefieldInstanceNumber();
		-- Back from a reconnect into another battle, or a 1.2.2 state with no read yet: the first read is the baseline.
		if not sameBattle or battleState.objectivesFrom ~= nil then
			battleState.pendingResult = nil;
			battleState.objectives, battleState.objectivesCheckUntil, battleState.objectivesFrom = nil, nil, nil;
		end
		local dead = UnitIsDeadOrGhost("player");
		Resolvers.ResumeBattleScopedCriteria(instanceMapID, sameBattle and battleState.open or nil, not isReloadingUi or Private.IsSecret(dead) or dead == true);
		lastBattlegroundMapID = instanceMapID;
		if not (retryClock and sameBattle) and not Private.IsSecret(winner) and winner ~= nil and winner ~= battleState.carriedWinner then
			recentBattlegroundWinMapID = instanceMapID;
		end
		return false;
	end
	if lastBattlegroundMapID == instanceMapID and not Resolvers.IsNewBattle(battleState, instanceMapID) then
		if Resolvers.pendingBattleEntryTime then
			Resolvers.UpdateBattleStart(battleState);
			return false;
		end
		if not Resolvers.IsSameBattle(battleState, instanceMapID) then
			local knownStart = tonumber(battleState.startedAt) ~= nil;
			if retryClock then
				local winner = GetBattlefieldWinner();
				if not Private.IsSecret(winner) and winner ~= nil then recentBattlegroundWinMapID = instanceMapID; end
			end
			Resolvers.ResetBattleScopedCriteria(instanceMapID);
			Resolvers.ResumeBattleScopedCriteria(instanceMapID, nil, true);
			battleState.startedAt, battleState.instance = Resolvers.GetBattleStartedAt(), Resolvers.GetBattlefieldInstanceNumber();
			battleState.objectives, battleState.objectivesCheckUntil = nil, nil;
			if knownStart then
				Resolvers.SeedFreshBattleObjectives(battleState, GetServerTime());
			end
		end
		return false;
	end
	if lastBattlegroundMapID then
		Resolvers.RecordCriteriaFail(CRITERIA_FAIL_EVENT.LEAVE_BATTLEGROUND, lastBattlegroundMapID);
	end
	recentBattlegroundWinMapID, Resolvers.pendingBattleInstance = nil, nil;
	battleState = { mapID = instanceMapID, instance = Resolvers.GetBattlefieldInstanceNumber(), open = {} };
	AchievementsCharacterDB.battleState = battleState;
	battleState.enteredAt = GetServerTime();
	Resolvers.pendingBattleEntryTime = battleState.enteredAt;
	Resolvers.UpdateBattleStart(battleState);
	-- A winner already visible at entry can belong to the previous game, even after a reload.
	local winner = GetBattlefieldWinner();
	if not Private.IsSecret(winner) then
		battleState.carriedWinner = winner;
	end
	-- An empty entry can be followed by the last result, even after a reload.
	if battleState.carriedWinner == nil then battleState.pendingResult = Resolvers.previousBattleResult; end
	Resolvers.ResetBattleScopedCriteria(instanceMapID);
	Resolvers.RecordCriteriaStart(CRITERIA_START_EVENT.START_BATTLEGROUND, instanceMapID);
	lastBattlegroundMapID = instanceMapID;

	Resolvers.IncrementCriteriaAssetProgress(CRITERIA_TYPE.PARTICIPATE_IN_BATTLEGROUND, instanceMapID, 1, nil, GetProgressCharacterName());
	RecordCriteriaEvent(CRITERIA_TYPE.PARTICIPATE_IN_BATTLEGROUND, instanceMapID, {
		mapID = instanceMapID,
		zoneAreaID = instanceMapID,
		sourceRaceID = GetPlayerRaceID(),
	}, "participate-bg-" .. tostring(instanceMapID));
	ScheduleItemUseCriteriaRefresh();
	return true;
end

-- Type 30 assets are scoreboard columns (WorldStateUI type 2): { asset, icon name, enUS column name }.
Resolvers.battlefieldObjectiveColumns = {
	[489] = { { 42, "flagcapture", "flag captures" }, { 44, "flagreturn", "flag returns" } },
	[529] = { { 122, "towercapture", "bases assaulted" }, { 123, "towerdefend", "bases defended" } },
	[30] = { { 63, "graveyardcapture", "graveyards assaulted" }, { 65, "graveyarddefend", "graveyards defended" }, { 61, "towercapture", "towers assaulted" }, { 64, "towerdefend", "towers defended" } },
	[566] = { { 183, "flagcapture", "flag captures" } },
	-- Forever's PvpStat names both 1027 and 1028 "Bases Assaulted": stat ID only.
	[2997] = { { 1026 }, { 1027 }, { 1028 } },
};

-- A column counts only when every source that names one names the same.
function Resolvers.GetBattlefieldObjectiveAsset(mapID, statID, icon, text)
	local columns = Resolvers.battlefieldObjectiveColumns[mapID];
	if not columns or Private.IsSecret(statID) or Private.IsSecret(icon) or Private.IsSecret(text) then
		return nil;
	end
	local iconKey = type(icon) == "string" and string.lower(icon):gsub("[^%w]", "") or "";
	local name = type(text) == "string" and Resolvers.IsEnglishClientLocale() and string.lower(text) or nil;
	local asset;
	for _, column in ipairs(columns) do
		if statID == column[1] or (column[2] and iconKey ~= "" and string.find(iconKey, column[2], 1, true)) or (column[3] and name == column[3]) then
			if asset then
				return nil;
			end
			asset = column[1];
		end
	end
	return asset;
end

function Resolvers.ReadBattlefieldObjectives(mapID)
	local values = {};
	if Achievements.IS_FOREVER then
		local pvp = rawget(_G, "C_PvP");
		local guid = UnitGUID("player");
		if type(pvp) ~= "table" or type(pvp.GetScoreInfoByPlayerGuid) ~= "function" or Private.IsSecret(guid) or type(guid) ~= "string" then
			return nil;
		end
		local info = pvp.GetScoreInfoByPlayerGuid(guid);
		if Private.IsSecret(info) or type(info) ~= "table" or Private.IsSecret(info.stats) or type(info.stats) ~= "table" then
			return nil;
		end
		if Private.IsSecret(info.guid) or (info.guid ~= nil and info.guid ~= guid) then
			return nil;
		end
		for _, stat in ipairs(info.stats) do
			local asset = not Private.IsSecret(stat) and type(stat) == "table" and Resolvers.GetBattlefieldObjectiveAsset(mapID, stat.pvpStatID, stat.iconName, stat.name);
			if asset then
				local value = stat.pvpStatValue;
				values[asset] = values[asset] == nil and (not Private.IsSecret(value) and type(value) == "number" and value or true) or false;
			end
		end
		return Resolvers.DropSharedObjectiveAssets(values);
	end
	local row = Resolvers.GetOwnBattlefieldScoreIndex();
	if not row then
		return nil;
	end
	for column = 1, GetNumBattlefieldStats() do
		local text, icon = GetBattlefieldStatInfo(column);
		local asset = Resolvers.GetBattlefieldObjectiveAsset(mapID, nil, icon, text);
		if asset then
			local value = GetBattlefieldStatData(row, column);
			values[asset] = values[asset] == nil and (not Private.IsSecret(value) and type(value) == "number" and value or true) or false;
		end
	end
	return Resolvers.DropSharedObjectiveAssets(values);
end

-- Two columns naming the same asset, readable or not: neither counts.
function Resolvers.DropSharedObjectiveAssets(values)
	for asset, value in pairs(values) do
		if type(value) ~= "number" then
			values[asset] = nil;
		end
	end
	return next(values) and values or nil;
end

-- A requeue can show an empty status, then replay the previous final scoreboard.
function Resolvers.RepeatedBattleScore(battle, values)
	local previous = battle.pendingResult or Resolvers.previousBattleResult;
	if not previous or not previous.objectives or not values or previous.mapID ~= battle.mapID or battle.decided or not battle.enteredAt
		or GetServerTime() - battle.enteredAt >= 60 or (battle.startedAt and battle.enteredAt - battle.startedAt >= 60) then
		return false;
	end
	local winner = GetBattlefieldWinner();
	if Private.IsSecret(winner) then winner = previous.winner; end
	if winner == nil and battle.startedAt then return false; end
	if winner ~= nil and winner ~= previous.winner then return false; end
	local matched;
	for asset, value in pairs(values) do
		if previous.objectives[asset] ~= value then return false; end
		if value > 0 or (battle.pendingResult and winner ~= nil) then matched = true; end
	end
	if not matched then return false; end
	battle.carriedWinner = winner;
	return true;
end

-- Scoreboard columns are per-battle totals: count only the rise since the saved last value.
function Resolvers.RecordBattlefieldObjectives(matchComplete)
	local instanceMapID = Resolvers.GetBattlegroundScoreMap();
	local battleState = AchievementsCharacterDB and AchievementsCharacterDB.battleState;
	if not instanceMapID or type(battleState) ~= "table" or tonumber(battleState.mapID) ~= instanceMapID then
		return false;
	end
	Resolvers.UpdateBattleStart(battleState);
	-- An old scoreboard must not set the baseline for a game already in progress.
	if not matchComplete and battleState.carriedWinner ~= nil and Resolvers.HasCarriedBattleWinner(battleState, GetBattlefieldWinner()) then
		return false;
	end
	local ok, values = pcall(Resolvers.ReadBattlefieldObjectives, instanceMapID);
	if not matchComplete and ok and Resolvers.RepeatedBattleScore(battleState, values) then return false; end
	if not ok or type(values) ~= "table" then
		return false;
	end
	local seen = battleState.objectives;
	if type(seen) ~= "table" then
		battleState.objectives, battleState.objectivesCheckUntil = values, nil;
		return false;
	end
	local checkUntil = tonumber(battleState.objectivesCheckUntil);
	if checkUntil then
		-- Right after entering, a score above zero is an older battle's scoreboard.
		if GetServerTime() < checkUntil then
			for _, value in pairs(values) do
				if value > 0 then
					return false;
				end
			end
		end
		battleState.objectivesCheckUntil = nil;
	end
	local recorded = false;
	for asset, value in pairs(values) do
		-- A partial scoreboard can hide individual columns until after the first read.
		local last = tonumber(seen[asset]);
		if last == nil or value >= last then
			seen[asset] = value;
		end
		if last and value > last then
			recorded = RecordCriteriaEvent(CRITERIA_TYPE.WORLD_STATE_UI_VALUE_MODIFIED, asset, { mapID = instanceMapID, zoneAreaID = instanceMapID, sourceRaceID = GetPlayerRaceID() }, nil, value - last) or recorded;
		end
	end
	return recorded;
end

function Resolvers.RequestBattlefieldObjectiveScore()
	Private.state = Private.state or {};
	local request = rawget(_G, "RequestBattlefieldScoreData");
	local instanceType, instanceMapID = Resolvers.GetKnownInstance();
	if Private.state.objectiveScoreRequestPending or type(request) ~= "function" or instanceType ~= "pvp" or not Resolvers.battlefieldObjectiveColumns[instanceMapID] then
		return false;
	end
	Private.state.objectiveScoreRequestPending = true;
	C_Timer.After(1, function()
		Private.state.objectiveScoreRequestPending = nil;
		pcall(request);
	end);
	return true;
end

function Resolvers.GetActiveArenaContext()
	local instanceType, instanceMapID = Resolvers.GetKnownInstance();
	if instanceType ~= "arena" then return nil, instanceType; end

	local teamSize, registeredMatch;
	for i = 1, GetMaxBattlefieldID() do
		local status, _, _, _, _, size, rated = GetBattlefieldStatus(i);
		if not Private.IsSecret(status) and status == "active" then
			if not Private.IsSecret(size) and (size == 2 or size == 3 or size == 5) then teamSize = size; end
			if not Private.IsSecret(rated) and type(rated) == "boolean" then registeredMatch = rated; end
			break;
		end
	end

	return {
		mapID = instanceMapID,
		zoneAreaID = instanceMapID,
		arenaTeamSize = teamSize,
		rated = registeredMatch,
		sourceRaceID = GetPlayerRaceID and GetPlayerRaceID() or nil,
	};
end

-- Name, deaths, team (0/1) and (Forever) GUID of a scoreboard row; Forever has only C_PvP.GetScoreInfo.
function Resolvers.GetBattlefieldScoreRow(index)
	if not Achievements.IS_FOREVER then
		local name, _, _, deaths, _, faction = GetBattlefieldScore(index);
		return name, deaths, faction;
	end
	local pvp = rawget(_G, "C_PvP");
	local info = type(pvp) == "table" and type(pvp.GetScoreInfo) == "function" and pvp.GetScoreInfo(index);
	if Private.IsSecret(info) or type(info) ~= "table" then
		return nil;
	end
	local deaths, guid = info.deaths, info.guid;
	if Private.IsSecret(deaths) then
		deaths = nil;
	end
	if Private.IsSecret(guid) then
		guid = nil;
	end
	return info.name, deaths, info.faction, guid;
end

-- Nil when a namesake makes your row ambiguous. Forever: GUID or full name first; a bare first name only when no row has a surname.
function Resolvers.GetOwnBattlefieldScoreIndex()
	local rows = GetNumBattlefieldScores();
	if Private.IsSecret(rows) or type(rows) ~= "number" then return nil; end
	if not Achievements.IS_FOREVER then
		local own;
		for i = 1, rows do
			if Private.IsSelfName((Resolvers.GetBattlefieldScoreRow(i))) then
				if own then
					return nil;
				end
				own = i;
			end
		end
		return own;
	end
	local playerGUID = UnitGUID("player");
	if Private.IsSecret(playerGUID) or type(playerGUID) ~= "string" or playerGUID == "" then
		playerGUID = nil;
	end
	local namedIndex, namedCount, bareIndex, bareCount, surnamed = nil, 0, nil, 0, false;
	for i = 1, rows do
		local rawName, _, _, guid = Resolvers.GetBattlefieldScoreRow(i);
		if playerGUID and guid == playerGUID then
			return i;
		end
		local name = Private.NormaliseForeverName(rawName);
		if name then
			surnamed = surnamed or name:find(" ", 1, true) ~= nil;
			local eligible = not playerGUID or not guid;
			if Private.IsSelfName(name) then
				namedIndex, namedCount = eligible and i or nil, namedCount + 1;
			elseif Private.IsSelfName(name, true) then
				bareIndex, bareCount = eligible and i or nil, bareCount + 1;
			end
		end
	end
	if namedCount == 1 then return namedIndex; end
	return not surnamed and bareCount == 1 and bareIndex or nil;
end

function Resolvers.GetPlayerBattlefieldFaction()
	local index = Resolvers.GetOwnBattlefieldScoreIndex();
	local faction = index and select(3, Resolvers.GetBattlefieldScoreRow(index));
	return not Private.IsSecret(faction) and tonumber(faction) or nil;
end

function Resolvers.PlayerIsOnlyLivingArenaScore()
	local ownIndex = Resolvers.GetOwnBattlefieldScoreIndex();
	local rows = GetNumBattlefieldScores();
	if not ownIndex or Private.IsSecret(rows) or rows ~= 10 then
		return false;
	end
	local teams, seen = { [0] = 0, [1] = 0 }, {};
	for i = 1, 10 do
		local name, deaths, faction = Resolvers.GetBattlefieldScoreRow(i);
		if Private.IsSecret(name) or type(name) ~= "string" or name == "" or seen[name]
			or Private.IsSecret(deaths) or type(deaths) ~= "number" or deaths < 0 or (deaths == 0) ~= (i == ownIndex)
			or Private.IsSecret(faction) or not teams[faction] then
			return false;
		end
		seen[name] = true;
		teams[faction] = teams[faction] + 1;
	end
	return teams[0] == 5 and teams[1] == 5;
end

function Resolvers.RecordLastManStanding(ctx)
	if type(ctx) ~= "table" or ctx.rated ~= true or tonumber(ctx.arenaTeamSize) ~= 5 then
		return false;
	end
	if Resolvers.PlayerIsOnlyLivingArenaScore() ~= true then
		return false;
	end
	return Achievements.markAchievementComplete and Achievements.markAchievementComplete(409, true) == true;
end

-- The bracket may be missing on entry, and the queue row can disappear before the final score.
function Resolvers.UpdateArenaBracket(state, ctx)
	if ctx.rated ~= nil then state.rated = ctx.rated; end
	state.arenaTeamSize = ctx.arenaTeamSize or state.arenaTeamSize;
	ctx.arenaTeamSize, ctx.rated = state.arenaTeamSize, state.rated;
	if state.pendingBracket and ctx.arenaTeamSize then
		state.pendingBracket = nil;
		return RecordCriteriaEvent(CRITERIA_TYPE.PARTICIPATE_IN_ARENA, ctx.mapID, ctx);
	end
	return false;
end

function Resolvers.RecordArenaParticipation(isReloadingUi, isInitialLogin)
	local ctx, otherZone = Resolvers.GetActiveArenaContext();
	if not ctx then
		-- Status updates can arrive mid-transfer. Only a world entry confirms departure.
		if isReloadingUi ~= nil and otherZone then
			AchievementsCharacterDB.arenaState = nil;
			Resolvers.pendingArenaLogin = nil;
		elseif isReloadingUi or isInitialLogin then
			Resolvers.pendingArenaLogin = true;
		end
		return false;
	end

	local resume = isReloadingUi or isInitialLogin or Resolvers.pendingArenaLogin;
	Resolvers.pendingArenaLogin = nil;
	local state = AchievementsCharacterDB.arenaState;
	if type(state) == "table" and state.mapID == ctx.mapID and not Resolvers.IsNewBattle(state, ctx.mapID) then
		state.instance = state.instance or Resolvers.GetBattlefieldInstanceNumber();
		state.startedAt = state.startedAt or Resolvers.GetBattleStartedAt();
		return Resolvers.UpdateArenaBracket(state, ctx);
	end
	state = { mapID = ctx.mapID, instance = Resolvers.GetBattlefieldInstanceNumber(), startedAt = Resolvers.GetBattleStartedAt(), enteredAt = GetServerTime() };
	AchievementsCharacterDB.arenaState = state;
	local winner = GetBattlefieldWinner();
	if resume then
		state.decided = not Private.IsSecret(winner) and winner ~= nil;
		Resolvers.UpdateArenaBracket(state, ctx);
		return false;
	end

	if not Private.IsSecret(winner) then state.carriedWinner = winner; end
	Resolvers.IncrementCriteriaAssetProgress(CRITERIA_TYPE.PARTICIPATE_IN_ARENA, ctx.mapID, 1, nil, GetProgressCharacterName());
	state.pendingBracket = true;
	Resolvers.UpdateArenaBracket(state, ctx);
	ScheduleItemUseCriteriaRefresh();
	return true;
end

function Resolvers.RecordArenaWin()
	local state = AchievementsCharacterDB.arenaState;
	if type(state) ~= "table" or (state.decided and state.pendingResult == nil and not state.checkSurvivors) then return false; end
	local ctx = Resolvers.GetActiveArenaContext();
	if not ctx or ctx.mapID ~= state.mapID or Resolvers.IsOtherBattleInstance(state) then
		return false;
	end
	Resolvers.UpdateArenaBracket(state, ctx);
	local winner = GetBattlefieldWinner();
	if Private.IsSecret(winner) or Resolvers.HasCarriedBattleWinner(state, winner) then return false; end
	state.carriedWinner = nil;
	if winner ~= 0 and winner ~= 1 and winner ~= 2 then return false; end

	local playerFaction = Resolvers.GetPlayerBattlefieldFaction();
	if playerFaction ~= 0 and playerFaction ~= 1 then
		return false;
	end

	-- The full roster can arrive after the winner.
	if state.checkSurvivors then
		if tonumber(winner) == playerFaction and Resolvers.RecordLastManStanding(ctx) then
			state.checkSurvivors = nil;
			return true;
		end
		return false;
	end

	-- Credit the known result now and retry only the missing queue details.
	local won = winner == playerFaction;
	local pending = state.pendingResult;
	if pending and pending.won ~= won then return false; end
	if ctx.rated == nil or (won and not ctx.arenaTeamSize) then
		pending = pending or { won = won, credited = {} };
		state.pendingResult = pending;
	else
		state.pendingResult = nil;
	end
	local firstResult = not state.decided;
	state.decided = true;
	if not won then
		if ctx.rated then
			Resolvers.RecordCriteriaFail(CRITERIA_FAIL_EVENT.LOSE_RANKED_ARENA_MATCH, 0);
		end
		return false;
	end

	ctx.creditedCriteria = pending and pending.credited;
	local recorded = firstResult and Resolvers.IncrementCriteriaAssetProgress(CRITERIA_TYPE.WIN_ARENA, ctx.mapID, 1, nil, GetProgressCharacterName());
	recorded = RecordCriteriaEvent(CRITERIA_TYPE.WIN_ARENA, ctx.mapID, ctx) or recorded;
	if ctx.rated then
		ctx.arenaRating = Resolvers.GetArenaRating(ctx.arenaTeamSize, true, true);
		Resolvers.RecordCriteriaStart(CRITERIA_START_EVENT.WIN_RANKED_ARENA_MATCH, 0);
		if not pending or not pending.ranked then
			recorded = Resolvers.IncrementCriteriaAssetProgress(CRITERIA_TYPE.WIN_RANKED_ARENA_MATCH, 0, 1, nil, GetProgressCharacterName()) or recorded;
			if pending then pending.ranked = true; end
		end
		recorded = RecordCriteriaEvent(CRITERIA_TYPE.WIN_RANKED_ARENA_MATCH, 0, ctx) or recorded;
		if ctx.arenaTeamSize == 5 then
			state.checkSurvivors = not Resolvers.RecordLastManStanding(ctx);
		end
	end
	if recorded then
		ScheduleItemUseCriteriaRefresh();
	end
	return recorded;
end

function Resolvers.RecordQuestAccepted(questID)
	if Private.IsSecret(questID) then return false; end
	questID = tonumber(questID);
	if not questID or questID == 0 then
		return false;
	end

	local recorded = Resolvers.RecordCriteriaStart(CRITERIA_START_EVENT.ACCEPT_QUEST, questID);
	if recorded and Achievements.RefreshCriteriaAchievements then
		Achievements.RefreshCriteriaAchievements(false);
	end
	return recorded;
end

do
local function NextDailyReset(now)
	local seconds = C_DateAndTime and C_DateAndTime.GetSecondsUntilDailyReset and C_DateAndTime.GetSecondsUntilDailyReset();
	return not Private.IsSecret(seconds) and type(seconds) == "number" and seconds > 0 and now + seconds or nil;
end

-- Count at most two boundaries: the next server day and the first missed day.
local function DailyResetsSince(period, now, upcoming)
	if type(period) ~= "table" then return 0; end
	if type(period.resetAt) == "number" then
		local previous = period.resetAt;
		if now < previous then return 0; end
		if upcoming then return upcoming - previous < 36 * 3600 and 1 or 2; end
		return now - previous < 25 * 3600 and 1 or 2;
	end
	if type(period.startedAt) ~= "number" then return 0; end
	-- Project the recovered reset backwards instead of assuming a full day after turn-in.
	local elapsed = (upcoming or now) - period.startedAt;
	local dayLength = upcoming and upcoming - now > 86400 and 25 * 3600 or 86400;
	if elapsed <= dayLength then return period.cleared and 1 or 0; end
	if upcoming then return elapsed <= dayLength + 86400 and 1 or 2; end
	return elapsed < 49 * 3600 and 1 or 2;
end

local function ExpireMissedDailyStreak(now, upcoming)
	local db = AchievementsCharacterDB;
	if not db.dailyQuestStreakLastDay or DailyResetsSince(db.dailyQuestTurnIns, now, upcoming) < 2 then return false; end
	db.dailyQuestStreakLastDay = nil;
	local changed = false;
	for _, criteria in ipairs(Resolvers.GetRecordableCriteriaByFailEvent(CRITERIA_FAIL_EVENT.DAILY_QUEST_STREAK_EXPIRED)) do
		if not IsAchievementSavedComplete(data.achievementByCriteria[criteria.id]) then
			changed = Resolvers.ResetCriteriaProgress(criteria.id) or changed;
		end
	end
	return changed;
end

-- Today's counter overlaps witnessed turn-ins. Bank its lower bound only at a reset.
local function CloseDailyCount(now, upcoming, cleared)
	local db = AchievementsCharacterDB;
	local count = tonumber(db.dailyQuestsCompletedLastSeen) or 0;
	if count <= 0 or (not cleared and DailyResetsSince(db.dailyQuestCountPeriod, now, upcoming) == 0) then return false; end
	db.dailyQuestsCompletedLastSeen, db.dailyQuestCountPeriod = 0, nil;
	local raised = Resolvers.SetCriteriaAssetProgressMax(CRITERIA_TYPE.DAILY_QUESTS_COMPLETED, 0, count);
	return Resolvers.RecordCriteriaFail(CRITERIA_FAIL_EVENT.DAILY_QUESTS_CLEARED, 0) or raised;
end

local function NewDailyTurnIn(questID)
	local db = AchievementsCharacterDB;
	local now = GetServerTime();
	local upcoming = NextDailyReset(now);
	CloseDailyCount(now, upcoming);
	local seen = db.dailyQuestTurnIns;
	if type(seen) ~= "table" or (not seen.startedAt and not seen.resetAt) or DailyResetsSince(seen, now, upcoming) > 0 then
		ExpireMissedDailyStreak(now, upcoming);
		seen = { startedAt = now };
		db.dailyQuestTurnIns = seen;
	end
	seen.resetAt = seen.resetAt or upcoming;
	if seen[questID] then return false; end
	seen[questID] = true;
	return true;
end

function Resolvers.RecordQuestTurnedIn(questID, moneyReward)
	if Private.IsSecret(questID) then return false; end
	questID = tonumber(questID);
	if not questID or questID == 0 then
		return false;
	end

	local quest = data.quests[questID];
	if quest and quest.daily == true and not NewDailyTurnIn(questID) then return false; end
	local recorded = false;
	moneyReward = not Private.IsSecret(moneyReward) and tonumber(moneyReward) or 0;
	local questContext = {
		questID = questID,
		moneyReward = moneyReward,
		mapID = GetCurrentMapID(),
		zoneAreaID = GetCurrentZoneAreaID and GetCurrentZoneAreaID() or nil,
		sourceRaceID = GetPlayerRaceID and GetPlayerRaceID() or nil,
		sourceFaction = Resolvers.GetPlayerFactionName and Resolvers.GetPlayerFactionName() or nil,
	};
	recorded = Resolvers.RecordCriteriaProgress(CRITERIA_TYPE.COMPLETE_QUEST, questID, 1, questContext, "quest-complete-" .. tostring(questID)) or recorded;
	if moneyReward > 0 then
		recorded = Resolvers.RecordMoneyCriteria(CRITERIA_TYPE.MONEY_EARNED_FROM_QUESTING, moneyReward, "quest-money-" .. tostring(questID)) or recorded;
	end

	if not quest or quest.daily ~= true then
		return recorded;
	end

	recorded = Resolvers.RecordCriteriaStart(CRITERIA_START_EVENT.COMPLETE_DAILY_QUEST, questID) or recorded;
	AchievementsCharacterDB = AchievementsCharacterDB or {};
	local period = AchievementsCharacterDB.dailyQuestTurnIns;
	local today = period.startedAt or period.resetAt;
	-- Upgrade the old local-date marker without giving a second streak credit.
	if type(AchievementsCharacterDB.dailyQuestStreakLastDay) == "string" and AchievementsCharacterDB.dailyQuestStreakLastDay == date("%Y-%m-%d") then
		AchievementsCharacterDB.dailyQuestStreakLastDay = today;
	end
	recorded = Resolvers.RecordCriteriaProgress(CRITERIA_TYPE.DAILY_QUESTS_COMPLETED, 0, 1, questContext, "daily-quest-" .. tostring(questID) .. ":" .. today) or recorded;
	if AchievementsCharacterDB.dailyQuestStreakLastDay ~= today then
		AchievementsCharacterDB.dailyQuestStreakLastDay = today;
		recorded = Resolvers.RecordCriteriaProgress(CRITERIA_TYPE.COMPLETE_ANY_DAILY_QUEST_PER_DAY, 0, 1, {}, "daily-streak-" .. today) or recorded;
	end
	if recorded and Achievements.RefreshCriteriaAchievements then
		Achievements.RefreshCriteriaAchievements(false);
	end
	return recorded;
end

function Resolvers.RecordDailyQuestResetCheck()
	AchievementsCharacterDB = AchievementsCharacterDB or {};
	local now = GetServerTime();
	local upcoming = NextDailyReset(now);
	local changed = ExpireMissedDailyStreak(now, upcoming);
	-- Attempts are session-only. Resume a saved streak without starting a new day.
	if AchievementsCharacterDB.dailyQuestStreakLastDay then
		for _, criteria in ipairs(Resolvers.GetCriteriaByStartEvent(CRITERIA_START_EVENT.COMPLETE_DAILY_QUEST)) do
			if criteria.type == CRITERIA_TYPE.COMPLETE_ANY_DAILY_QUEST_PER_DAY and (tonumber(criteria.startTimer) or 0) == 0
				and not Resolvers.CriteriaAttemptActive(criteria) then
				changed = Resolvers.StartCriteriaAttempt(criteria, true) or changed;
			end
		end
	end
	local db = AchievementsCharacterDB;
	local currentCount = DailyQuestCount();
	local cleared = currentCount == 0 and (tonumber(db.dailyQuestsCompletedLastSeen) or 0) > 0;
	changed = CloseDailyCount(now, upcoming, cleared) or changed;
	local seen = db.dailyQuestTurnIns;
	if type(seen) == "table" and not seen.resetAt then
		-- Seeing a zero proves a reset, but the observation time need not be the reset time.
		if cleared then
			seen.cleared = true;
		elseif DailyResetsSince(seen, now, upcoming) == 0 then
			seen.resetAt = upcoming;
		end
	end
	if currentCount and currentCount > 0 then
		db.dailyQuestCountPeriod = db.dailyQuestCountPeriod or { startedAt = now };
		db.dailyQuestsCompletedLastSeen = math.max(tonumber(db.dailyQuestsCompletedLastSeen) or 0, currentCount);
	end
	local period = db.dailyQuestCountPeriod;
	if period then period.resetAt = period.resetAt or upcoming; end

	return changed;
end

end

-- Player auras as of the last UNIT_AURA; the bootstrap drops it on every player UNIT_AURA.
function Resolvers.GetPlayerAuraSnapshot()
	local snapshot = Resolvers.playerAuraSnapshot;
	if not snapshot then
		snapshot = Resolvers.BuildPlayerAuraSnapshot("player");
		Resolvers.playerAuraSnapshot = snapshot;
	end
	return snapshot;
end

function Resolvers.PlayerHasAuraSpell(spellID)
	spellID = tonumber(spellID) or 0;
	if spellID == 0 or not API.UnitAura then
		return nil;
	end

	return Resolvers.GetPlayerAuraSnapshot().spellIDs[spellID] == true;
end

function Resolvers.GetNumPlayerTalentGroups()
	local ok, count = pcall(GetNumTalentGroups, false, false);
	if ok and tonumber(count) then
		return tonumber(count);
	end
	ok, count = pcall(GetNumTalentGroups);
	if ok and tonumber(count) then
		return tonumber(count);
	end

	ok, count = pcall(GetNumSpecGroups, false);
	if ok and tonumber(count) then
		return tonumber(count);
	end
	ok, count = pcall(GetNumSpecGroups);
	if ok and tonumber(count) then
		return tonumber(count);
	end

	return nil;
end

function Resolvers.GetActivePlayerTalentGroup()
	local ok, group = pcall(C_SpecializationInfo.GetActiveSpecGroup, false, false);
	if ok and tonumber(group) then
		return tonumber(group);
	end
	ok, group = pcall(C_SpecializationInfo.GetActiveSpecGroup);
	if ok and tonumber(group) then
		return tonumber(group);
	end

	ok, group = pcall(GetActiveTalentGroup, false, false);
	if ok and tonumber(group) then
		return tonumber(group);
	end
	ok, group = pcall(GetActiveTalentGroup);
	if ok and tonumber(group) then
		return tonumber(group);
	end

	return nil;
end

function Resolvers.PlayerHasDualTalentSpecialization()
	local talentGroups = Resolvers.GetNumPlayerTalentGroups();
	if talentGroups and talentGroups > 1 then
		return true;
	end

	local activeGroup = Resolvers.GetActivePlayerTalentGroup();
	if activeGroup and activeGroup > 1 then
		return true;
	end

	if talentGroups == nil and activeGroup == nil then
		return nil;
	end
	return false;
end

do
local SOUL_OF_IRON_AURA_SPELL_IDS = { 364487, 364282, 364001 };
local SOUL_OF_IRON_FAILURE_AURA_SPELL_IDS = { 364226, 364227, 364228, 364456 };
local SOUL_OF_IRON_TRACKER_ACHIEVEMENTS = { [15332] = true, [16437] = true };
local SPECIAL_TITLE_ACHIEVEMENTS = {
	[15018] = 697,
	[16433] = 756,
};
local SOUL_OF_IRON_BOSS_ACHIEVEMENTS = {
	[11502] = 15330,
	[11583] = 15333,
	[15727] = 15334,
	[15990] = 15335,
};
local SOUL_OF_IRON_ACHIEVEMENT_BOSS_NPCS = {
	[15330] = 11502,
	[15333] = 11583,
	[15334] = 15727,
	[15335] = 15990,
};

local function BuildAuraNameLookup(spellIDs, fallbackNames)
	local names = {};
	for _, spellID in ipairs(spellIDs) do
		local name = API.GetSpellInfo(spellID);
		if type(name) == "string" and name ~= "" then
			names[name] = true;
		end
	end
	if type(fallbackNames) == "table" then
		for _, name in ipairs(fallbackNames) do
			if type(name) == "string" and name ~= "" then
				names[name] = true;
			end
		end
	end
	return names;
end

local function BuildSoulOfIronAuraNameLookup()
	local fallbackNames = { "Soul of Iron" };
	local description = Resolvers.GetClientLocaleText("criteriaTrees", 138593, "description");
	if description then
		tinsert(fallbackNames, description);
	end
	return BuildAuraNameLookup(SOUL_OF_IRON_AURA_SPELL_IDS, fallbackNames);
end

local function BuildSoulOfIronFailureAuraNameLookup()
	return BuildAuraNameLookup(SOUL_OF_IRON_FAILURE_AURA_SPELL_IDS, { "Tarnished Soul", "Perished at Level" });
end

local function PlayerHasAnyAuraSpellOrName(spellIDs, cacheField, buildNameLookup, auraSnapshot)
	if not auraSnapshot and API.UnitAura then
		auraSnapshot = Resolvers.GetPlayerAuraSnapshot();
	end
	if auraSnapshot then
		local auraSpellIDs = auraSnapshot.spellIDs or {};
		for _, spellID in ipairs(spellIDs) do
			spellID = tonumber(spellID) or 0;
			if spellID ~= 0 and auraSpellIDs[spellID] then
				return true;
			end
		end

		Private.state = Private.state or {};
		Private.state[cacheField] = Private.state[cacheField] or buildNameLookup();
		local names = Private.state[cacheField];
		local auraNames = auraSnapshot.names or {};
		for name in pairs(names) do
			if auraNames[name] then
				return true;
			end
		end

		return false;
	end

	for _, spellID in ipairs(spellIDs) do
		if Resolvers.PlayerHasAuraSpell(spellID) == true then
			return true;
		end
	end

	Private.state = Private.state or {};
	Private.state[cacheField] = Private.state[cacheField] or buildNameLookup();
	local names = Private.state[cacheField];
	for filterIndex = 1, 2 do
		local filter = filterIndex == 1 and "HELPFUL" or "HARMFUL";
		for auraIndex = 1, 40 do
			local name = API.UnitAura("player", auraIndex, filter);
			local nameSecret = Private.IsSecret(name);
			if not nameSecret and not name then
				break;
			end
			if not nameSecret and names[name] then
				return true;
			end
		end
	end

	return false;
end

function Resolvers.PlayerHasSoulOfIronTerminated(auraSnapshot)
	return PlayerHasAnyAuraSpellOrName(SOUL_OF_IRON_FAILURE_AURA_SPELL_IDS, "soulOfIronFailureAuraNames", BuildSoulOfIronFailureAuraNameLookup, auraSnapshot) == true;
end

function Resolvers.PlayerHasSoulOfIron(auraSnapshot)
	if Resolvers.PlayerHasSoulOfIronTerminated(auraSnapshot) then
		return false;
	end
	return PlayerHasAnyAuraSpellOrName(SOUL_OF_IRON_AURA_SPELL_IDS, "soulOfIronAuraNames", BuildSoulOfIronAuraNameLookup, auraSnapshot) == true;
end

local function HasSavedCriteriaAssetProgress(criteriaType, assetID)
	local allProgress = Resolvers.GetSavedCriteriaAssetProgress(criteriaType, assetID);
	local typeProgress = allProgress and allProgress[criteriaType];
	local progress = typeProgress and typeProgress[assetID];
	if not progress then
		return false;
	end
	return progress.completed == true or (tonumber(progress.quantity) or 0) > 0;
end

local function ResolveSoulOfIronBossAchievement(achievementID)
	local creatureID = SOUL_OF_IRON_ACHIEVEMENT_BOSS_NPCS[achievementID];
	if not creatureID then
		return nil;
	end

	local completed = (achievementID == 15330 and Resolvers.PlayerHasTitle(757) == true)
		or (Resolvers.PlayerHasSoulOfIron() == true and HasSavedCriteriaAssetProgress(CRITERIA_TYPE.KILL_NPC, creatureID));
	return completed, completed and 1 or 0, 1;
end

local function GetPlayerLevel()
	return tonumber(UnitLevel("player")) or 0;
end

function Resolvers.ResolveSpecialAchievementState(achievementID)
	achievementID = tonumber(achievementID) or 0;
	if achievementID == 0 then
		return nil;
	end

	if SOUL_OF_IRON_TRACKER_ACHIEVEMENTS[achievementID] then
		local completed = Resolvers.PlayerHasSoulOfIron() == true;
		return completed, completed and 1 or 0, 1;
	end

	if achievementID == 16433 then
		local completed = Resolvers.PlayerHasTitle(756) == true or (Resolvers.PlayerHasSoulOfIron() == true and GetPlayerLevel() >= 60);
		return completed, completed and 1 or 0, 1;
	end

	local bossCompleted, bossQuantity, bossRequiredQuantity = ResolveSoulOfIronBossAchievement(achievementID);
	if bossCompleted ~= nil then
		return bossCompleted, bossQuantity, bossRequiredQuantity;
	end

	local titleID = SPECIAL_TITLE_ACHIEVEMENTS[achievementID];
	if titleID then
		local completed = Resolvers.PlayerHasTitle(titleID) == true;
		return completed, completed and 1 or 0, 1;
	end

	return nil;
end

Achievements.ResolveSpecialAchievementState = Resolvers.ResolveSpecialAchievementState;

function Resolvers.IsSpecialAchievementID(achievementID)
	return SOUL_OF_IRON_TRACKER_ACHIEVEMENTS[achievementID] ~= nil or achievementID == 16433 or SOUL_OF_IRON_ACHIEVEMENT_BOSS_NPCS[achievementID] ~= nil or SPECIAL_TITLE_ACHIEVEMENTS[achievementID] ~= nil;
end

local NAXXRAMAS_MAP_ID = 533;
local NAXXRAMAS_BOSS_TOKENS = {
	[15956] = "anubrekhan",
	[15953] = "faerlina",
	[15952] = "maexxna",
	[15954] = "noth",
	[15936] = "heigan",
	[16011] = "loatheb",
	[16061] = "razuvious",
	[16060] = "gothik",
	[16064] = "korthazz",
	[16065] = "blaumeux",
	[16063] = "zeliek",
	[16062] = "mograine",
	[16028] = "patchwerk",
	[15931] = "grobbulus",
	[15932] = "gluth",
	[15928] = "thaddius",
	[15989] = "sapphiron",
	[15990] = "kelthuzad",
};
local NAXXRAMAS_REQUIRED_TOKENS = {
	"anubrekhan", "faerlina", "maexxna", "noth", "heigan", "loatheb",
	"razuvious", "gothik", "korthazz", "blaumeux", "zeliek", "mograine",
	"patchwerk", "grobbulus", "gluth", "thaddius", "sapphiron", "kelthuzad",
};

local function IsCurrentNaxxramas()
	return GetCurrentMapID() == NAXXRAMAS_MAP_ID;
end

local function GetSpecialProgressStore()
	AchievementsCharacterDB = AchievementsCharacterDB or {};
	AchievementsCharacterDB.specialAchievementProgress = AchievementsCharacterDB.specialAchievementProgress or {};
	return AchievementsCharacterDB.specialAchievementProgress;
end

local function GetWeeklyLockoutKey()
	local now = GetServerTime();
	local resetSeconds;
	local ok, seconds = pcall(C_DateAndTime.GetSecondsUntilWeeklyReset);
	if ok then
		resetSeconds = tonumber(seconds);
	end
	if resetSeconds and resetSeconds > 0 then
		return "naxx:" .. tostring(math.floor((now + resetSeconds) / 60));
	end
	return "naxx-week:" .. tostring(math.floor(now / 604800));
end

local function GetSoulOfIronNaxxAttempt(create)
	if not IsCurrentNaxxramas() then
		return nil;
	end

	local store = GetSpecialProgressStore();
	local key = GetWeeklyLockoutKey();
	local attempt = store.soulOfIronNaxx;
	if attempt and attempt.key ~= key then
		attempt = nil;
	end
	if not attempt and create then
		attempt = { key = key, kills = {}, failed = false };
		store.soulOfIronNaxx = attempt;
	end
	return attempt;
end

local function NaxxramasAttemptComplete(attempt)
	if not attempt or attempt.failed or type(attempt.kills) ~= "table" then
		return false;
	end
	for _, token in ipairs(NAXXRAMAS_REQUIRED_TOKENS) do
		if not attempt.kills[token] then
			return false;
		end
	end
	return true;
end

local function MarkSpecialAchievementComplete(achievementID, showAlert)
	if Achievements.markAchievementComplete then
		return Achievements.markAchievementComplete(achievementID, showAlert) == true;
	end
	return false;
end

function Resolvers.RecordSoulOfIronBossKill(creatureID)
	creatureID = tonumber(creatureID) or 0;
	if creatureID == 0 or Resolvers.PlayerHasSoulOfIron() ~= true then
		return false;
	end

	local recorded = false;
	local achievementID = SOUL_OF_IRON_BOSS_ACHIEVEMENTS[creatureID];
	if achievementID then
		recorded = MarkSpecialAchievementComplete(achievementID, true) or recorded;
	end

	local token = NAXXRAMAS_BOSS_TOKENS[creatureID];
	if token then
		local attempt = GetSoulOfIronNaxxAttempt(true);
		if attempt and not attempt.failed then
			attempt.kills = attempt.kills or {};
			attempt.kills[token] = true;
			if NaxxramasAttemptComplete(attempt) then
				recorded = MarkSpecialAchievementComplete(15637, true) or recorded;
			end
		end
	end

	return recorded;
end

local function SoulOfIronNaxxBossCombatActive()
	Private.state = Private.state or {};
	local active = Private.state.soulOfIronNaxxBossActive;
	return active and active.lastSeen and (Resolvers.GetNow() - active.lastSeen) <= 120;
end

local function SoulOfIronDestIsGroupPlayer(destGUID, destFlags)
	if destGUID and destGUID == UnitGUID("player") then
		return true;
	end
	return destFlags
		and COMBATLOG_OBJECT_TYPE_PLAYER
		and HasFlag(destFlags, COMBATLOG_OBJECT_TYPE_PLAYER)
		and (HasFlag(destFlags, COMBATLOG_OBJECT_AFFILIATION_MINE or 0x00000001)
			or HasFlag(destFlags, COMBATLOG_OBJECT_AFFILIATION_PARTY or 0x00000002)
			or HasFlag(destFlags, COMBATLOG_OBJECT_AFFILIATION_RAID or 0x00000004));
end

function Resolvers.RecordSoulOfIronNaxxRaidDeath()
	local attempt = GetSoulOfIronNaxxAttempt(false);
	if not attempt or attempt.failed or not SoulOfIronNaxxBossCombatActive() then
		return false;
	end
	attempt.failed = true;
	return true;
end

function Resolvers.RecordSoulOfIronNaxxCombatLog(subevent, sourceGUID, sourceFlags, destGUID, destFlags)
	local instanceMapID = Resolvers.cachedInstanceMapID;
	if instanceMapID == nil then
		if not IsCurrentNaxxramas() then
			return false;
		end
	elseif instanceMapID ~= NAXXRAMAS_MAP_ID then
		return false;
	end

	local sourceCreatureID = GetCreatureIDFromGUID(sourceGUID);
	local destCreatureID = GetCreatureIDFromGUID(destGUID);
	local bossToken = (sourceCreatureID and NAXXRAMAS_BOSS_TOKENS[sourceCreatureID]) or (destCreatureID and NAXXRAMAS_BOSS_TOKENS[destCreatureID]);
	if bossToken then
		Private.state = Private.state or {};
		Private.state.soulOfIronNaxxBossActive = { token = bossToken, lastSeen = Resolvers.GetNow() };
		-- Aura state kept by RecordPlayerAuraCriteria; nil (not yet seen) opens no attempt.
		if Private.state.lastSoulOfIronAura == true then
			GetSoulOfIronNaxxAttempt(true);
		end
	end

	if (subevent == "UNIT_DIED" or subevent == "UNIT_DESTROYED")
		and SoulOfIronDestIsGroupPlayer(destGUID, destFlags)
	then
		return Resolvers.RecordSoulOfIronNaxxRaidDeath();
	end

	return false;
end

end

function Resolvers.RecordPlayerAuraCriteria(unit)
	if Private.IsSecret(unit) or (unit and unit ~= "player") then
		return false;
	end

	Private.state = Private.state or {};
	Private.state.criteriaAuraStates = Private.state.criteriaAuraStates or {};
	local auraStates = Private.state.criteriaAuraStates;
	local auraSnapshot = Resolvers.BuildPlayerAuraSnapshot("player");
	Resolvers.playerAuraSnapshot = auraSnapshot;
	local auraSpellIDs = auraSnapshot.spellIDs or {};
	local auraCriteria = Resolvers.GetAuraCriteriaCache();
	AchievementsCharacterDB = AchievementsCharacterDB or {};
	AchievementsCharacterDB.criteriaAuraGains = AchievementsCharacterDB.criteriaAuraGains or {};
	local gainStates = AchievementsCharacterDB.criteriaAuraGains;
	local checkedAuras = {};
	local checkedAuraGains = {};
	local refreshTypes;
	local needsFullRefresh = false;
	local recorded = false;
	local hasSoulOfIron = Resolvers.PlayerHasSoulOfIron(auraSnapshot) == true;
	if Private.state.lastSoulOfIronAura ~= hasSoulOfIron then
		Private.state.lastSoulOfIronAura = hasSoulOfIron;
		needsFullRefresh = true;
		recorded = true;
	end

	-- Saved so a reload or relog with the aura still up is no new gain; an unknown (nil) state gives no credit.
	for _, criteria in ipairs(auraCriteria.gains) do
		local auraSpellID = tonumber(criteria.asset) or 0;
		if auraSpellID ~= 0 and not checkedAuraGains[auraSpellID] then
			checkedAuraGains[auraSpellID] = true;
			if checkedAuras[auraSpellID] == nil then
				checkedAuras[auraSpellID] = auraSpellIDs[auraSpellID] == true;
			end
			local hasAura = checkedAuras[auraSpellID];
			local gained = hasAura and gainStates[auraSpellID] == false;
			if hasAura or not auraSnapshot.incomplete then
				gainStates[auraSpellID] = hasAura;
			end
			if gained then
				local ctx = {
					mapID = GetCurrentMapID(),
					zoneAreaID = GetCurrentZoneAreaID and GetCurrentZoneAreaID() or nil,
					sourceRaceID = GetPlayerRaceID and GetPlayerRaceID() or nil,
				};
				if Resolvers.RecordCriteriaProgress(CRITERIA_TYPE.GAIN_AURA, auraSpellID, 1, ctx, "gain-aura-" .. tostring(auraSpellID)) then
					recorded = true;
					refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.GAIN_AURA);
				end
			end
		end
	end

	for _, criteria in ipairs(auraCriteria.starts) do
		local startSpellID = criteria.startAsset ~= 0 and criteria.startAsset or criteria.asset;
		startSpellID = tonumber(startSpellID) or 0;
		if startSpellID ~= 0 then
			if checkedAuras[startSpellID] == nil then
				checkedAuras[startSpellID] = auraSpellIDs[startSpellID] == true;
			end
			if checkedAuras[startSpellID] and Resolvers.StartCriteriaAttempt(criteria) then
				recorded = true;
				refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, criteria.type);
			end
		end
	end

	for _, criteria in ipairs(auraCriteria.fails) do
		local failSpellID = criteria.failAsset ~= 0 and criteria.failAsset or criteria.asset;
		failSpellID = tonumber(failSpellID) or 0;
		if failSpellID ~= 0 then
			if checkedAuras[failSpellID] == nil then
				checkedAuras[failSpellID] = auraSpellIDs[failSpellID] == true;
			end
			local hasAura = checkedAuras[failSpellID];
			local lostAura = criteria.failEvent == CRITERIA_FAIL_EVENT.LOSE_AURA and auraStates[failSpellID] == true and hasAura == false;
			local gainedAura = criteria.failEvent ~= CRITERIA_FAIL_EVENT.LOSE_AURA and hasAura == true;
			if (lostAura or gainedAura) and Resolvers.RecordCriteriaFail(criteria.failEvent, failSpellID) then
				recorded = true;
				refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, criteria.type);
			end
		end
	end

	for spellID, hasAura in pairs(checkedAuras) do
		auraStates[spellID] = hasAura;
	end

	if recorded and needsFullRefresh then
		if Achievements.ScheduleCriteriaRefresh then
			Achievements.ScheduleCriteriaRefresh(true, 0.35, "unit-aura");
		elseif Achievements.RefreshCriteriaAchievements then
			Achievements.RefreshCriteriaAchievements(true);
		end
	elseif recorded then
		Resolvers.ScheduleCriteriaTypesRefresh(refreshTypes or CRITERIA_TYPE.GAIN_AURA, true, 0.35, "unit-aura");
	end
	return recorded;
end

function Resolvers.HookTableFunction(apiTable, methodName, callback)
	if type(apiTable) == "table" and type(apiTable[methodName]) == "function" then
		hooksecurefunc(apiTable, methodName, callback);
		return true;
	end
	return false;
end

function Resolvers.HookGlobalFunction(functionName, callback)
	if type(_G[functionName]) == "function" then
		hooksecurefunc(functionName, callback);
		return true;
	end
	return false;
end

local function HookItemUseCriteria()
	if Resolvers.itemUseHooksInstalled then
		return true;
	end

	Resolvers.itemUseHooksInstalled = true;
	Resolvers.HookTableFunction(C_Container, "UseContainerItem", function(bagID, slotID)
		Resolvers.RecordVendorItemSale(bagID, slotID);
		RecordUsedItemID(GetContainerItemIDCompat(bagID, slotID));
	end);
	Resolvers.HookGlobalFunction("UseContainerItem", function(bagID, slotID)
		Resolvers.RecordVendorItemSale(bagID, slotID);
		RecordUsedItemID(GetContainerItemIDCompat(bagID, slotID));
	end);
	Resolvers.HookGlobalFunction("UseInventoryItem", function(slotID)
		RecordUsedItemID(GetInventoryItemID("player", slotID));
	end);
	Resolvers.HookTableFunction(C_Item, "UseItemByName", function(itemInfo)
		RecordUsedItemID(ExtractItemIDFromItemInfo(itemInfo));
	end);
	Resolvers.HookGlobalFunction("UseItemByName", function(itemInfo)
		RecordUsedItemID(ExtractItemIDFromItemInfo(itemInfo));
	end);

	return true;
end

local function ResolveUseItem(context)
	return ResolveSavedProgress(context);
end

function Resolvers.ResolveSimpleSavedProgress(context)
	return ResolveSavedProgress(context);
end

function Resolvers.ResolveGainAura(context)
	local criteria = context.criteria;
	local requiredQuantity = context.requiredQuantity or GetRequiredQuantity(context.criteriaTree);
	if criteria and criteria.asset == Resolvers.dualTalentSpecializationSpellID and Resolvers.PlayerHasDualTalentSpecialization() == true then
		return BuildResult(true, requiredQuantity, requiredQuantity, nil, "dual-talent-specialization");
	end
	if criteria and criteria.asset and criteria.asset ~= 0 and requiredQuantity <= 1 and not Private.IsStatisticAchievement(context.achievement) and Resolvers.PlayerHasAuraSpell(criteria.asset) == true then
		local ctx = {
			mapID = GetCurrentMapID(),
			zoneAreaID = GetCurrentZoneAreaID and GetCurrentZoneAreaID() or nil,
			sourceRaceID = GetPlayerRaceID and GetPlayerRaceID() or nil,
		};
		if EvaluateCriteriaModifier(criteria, ctx) then
			return BuildResult(true, requiredQuantity, requiredQuantity, nil, "gain-aura-live");
		end
	end
	return ResolveSavedProgress(context);
end

function Resolvers.RecordDualTalentSpecializationCriteria()
	if Resolvers.PlayerHasDualTalentSpecialization() ~= true then
		return false;
	end
	return Resolvers.SetCriteriaAssetProgressMax(CRITERIA_TYPE.GAIN_AURA, Resolvers.dualTalentSpecializationSpellID, 1, GetProgressCharacterName());
end

function Resolvers.GetCurrencyQuantity(currencyID)
	currencyID = tonumber(currencyID);
	if not currencyID or currencyID == 0 then
		return nil;
	end

	local ok, info = pcall(C_CurrencyInfo.GetCurrencyInfo, currencyID);
	if ok and type(info) == "table" then
		return tonumber(info.totalEarned) or tonumber(info.quantity);
	end

	local legacyOK, _, quantity = pcall(GetCurrencyInfo, currencyID);
	if legacyOK then
		return tonumber(quantity);
	end

	return nil;
end

function Resolvers.ResolveCurrencyGained(context)
	local criteria = context.criteria;
	local requiredQuantity = context.requiredQuantity or GetRequiredQuantity(context.criteriaTree);
	if not criteria or not criteria.asset or criteria.asset == 0 then
		return ResolveSavedProgress(context);
	end

	local quantity = Resolvers.GetCurrencyQuantity(criteria.asset);
	if quantity == nil then
		return ResolveSavedProgress(context);
	end

	quantity = ApplySavedProgressQuantity(context, quantity, requiredQuantity);
	return BuildResult(quantity >= requiredQuantity, quantity, requiredQuantity, nil, "currency-gained");
end

function Resolvers.GetCurrencyCriteriaAssets()
	if Resolvers.currencyCriteriaAssets then
		return Resolvers.currencyCriteriaAssets;
	end
	local assets, listed = {}, {};
	for _, criteria in pairs(CRITERIA_DATA) do
		if Resolvers.IsClientRecordableCriteria(criteria) and criteria.type == CRITERIA_TYPE.CURRENCY_GAINED and criteria.asset and criteria.asset ~= 0 and not listed[criteria.asset] then
			listed[criteria.asset] = true;
			assets[#assets + 1] = criteria.asset;
		end
	end
	table.sort(assets);
	Resolvers.currencyCriteriaAssets = assets;
	return assets;
end

function Resolvers.RecordCurrencyScan()
	AchievementsCharacterDB = AchievementsCharacterDB or {};
	AchievementsCharacterDB.currencyLastSeen = AchievementsCharacterDB.currencyLastSeen or {};
	local seen = AchievementsCharacterDB.currencyLastSeen;
	local recorded = false;

	for _, currencyID in ipairs(Resolvers.GetCurrencyCriteriaAssets()) do
		local quantity = Resolvers.GetCurrencyQuantity(currencyID);
		if quantity ~= nil then
			local previous = seen[currencyID];
			seen[currencyID] = quantity;
			if previous ~= nil and quantity > previous then
				recorded = Resolvers.RecordCriteriaProgress(CRITERIA_TYPE.CURRENCY_GAINED, currencyID, quantity - previous, { currencyID = currencyID }, "currency-" .. tostring(currencyID)) or recorded;
			end
		end
	end

	if recorded and Achievements.RefreshCriteriaAchievements then
		Achievements.RefreshCriteriaAchievements(true);
	end
	return recorded;
end

function Resolvers.GetArenaRating(teamSize, personal, current)
	if Private.IsSecret(teamSize) or (teamSize ~= 2 and teamSize ~= 3 and teamSize ~= 5) then return nil; end
	local usesTeams = Resolvers.CurrentArenaSeasonUsesTeams();
	if usesTeams and GetArenaTeam then
		for i = 1, MAX_ARENA_TEAMS or 3 do
			local _, size, rating, _, _, _, _, _, _, _, playerRating = GetArenaTeam(i);
			if not Private.IsSecret(size) and size == teamSize then
				-- The tenth return is the team's rank. The eleventh is the player's rating.
				if personal then rating = playerRating; end
				return not Private.IsSecret(rating) and tonumber(rating) or nil;
			end
		end
	elseif usesTeams == false and personal and GetPersonalRatedInfo then
		local index = teamSize == 2 and 1 or teamSize == 3 and 2 or 3;
		local rating, best, _, _, _, _, _, _, _, _, _, size = GetPersonalRatedInfo(index);
		if Private.IsSecret(size) or size ~= teamSize then return nil; end
		rating = not Private.IsSecret(rating) and tonumber(rating) or nil;
		if not current and not Private.IsSecret(best) and type(best) == "number" then
			return math.max(best, rating or 0);
		end
		return rating;
	end
end

Resolvers.timeEventArenaSeasonStarts = Resolvers.timeEventArenaSeasonStarts or {
	[156] = 1,
	[159] = 2,
	[162] = 3,
	[165] = 4,
	[268] = 1,
	[270] = 5,
	[276] = 6,
	[283] = 7,
	[290] = 8,
	[135] = 9,
};

function Resolvers.GetCurrentArenaSeason(ctx)
	if type(ctx) == "table" then
		local season = tonumber(ctx.currentArenaSeason) or tonumber(ctx.arenaSeason);
		if season then
			return season;
		end
	end

	if GetCurrentArenaSeason then
		local ok, season = pcall(GetCurrentArenaSeason);
		if ok and not Private.IsSecret(season) then
			return tonumber(season);
		end
	end

	return nil;
end

function Resolvers.IsArenaSeasonActive(ctx)
	if type(ctx) == "table" and ctx.arenaSeasonActive ~= nil then
		return ctx.arenaSeasonActive == true;
	end

	if IsArenaSeasonActive then
		local ok, active = pcall(IsArenaSeasonActive);
		if ok and not Private.IsSecret(active) then
			return active == true;
		end
	end

	return nil;
end

function Resolvers.CurrentArenaSeasonUsesTeams()
	if not GetCurrentArenaSeasonUsesTeams then return nil; end
	local usesTeams = GetCurrentArenaSeasonUsesTeams();
	if not Private.IsSecret(usesTeams) and type(usesTeams) == "boolean" then
		return usesTeams;
	end
end

function Resolvers.EvaluateKnownTimeEventPassed(ctx, asset)
	asset = tonumber(asset) or 0;
	if type(ctx) == "table" and type(ctx.timeEventsPassed) == "table" and ctx.timeEventsPassed[asset] ~= nil then
		return ctx.timeEventsPassed[asset] == true;
	end

	local requiredSeason = Resolvers.timeEventArenaSeasonStarts and Resolvers.timeEventArenaSeasonStarts[asset];
	if not requiredSeason then
		return nil;
	end

	local currentSeason = Resolvers.GetCurrentArenaSeason(ctx);
	if currentSeason and currentSeason > 0 then
		return currentSeason >= requiredSeason;
	end

	if asset == 268 then
		local active = Resolvers.IsArenaSeasonActive(ctx);
		if active ~= nil then
			return active;
		end
		local usesTeams = Resolvers.CurrentArenaSeasonUsesTeams();
		if usesTeams ~= nil then
			return usesTeams;
		end
	end

	return false;
end

function Resolvers.ResolveArenaRating(context, personal)
	local criteria = context.criteria;
	local requiredQuantity = context.requiredQuantity or GetRequiredQuantity(context.criteriaTree);
	if not criteria or not criteria.asset or criteria.asset == 0 then
		return ResolveSavedProgress(context);
	end

	if not EvaluateCriteriaModifier(criteria) then return ResolveSavedProgress(context); end
	local rating = Resolvers.GetArenaRating(criteria.asset, personal);
	if not rating then
		return ResolveSavedProgress(context);
	end

	rating = ApplySavedProgressQuantity(context, rating, requiredQuantity);
	return BuildResult(rating >= requiredQuantity, rating, requiredQuantity, nil, personal and "personal-arena-rating" or "team-arena-rating");
end

function Resolvers.NormalizeCriteriaText(text)
	if type(text) ~= "string" then
		return nil;
	end
	text = Resolvers.LocaleLower(text);
	text = string.gsub(text, "|c%x%x%x%x%x%x%x%x", "");
	text = string.gsub(text, "|r", "");
	text = string.gsub(text, "^%s+", "");
	text = string.gsub(text, "%s+$", "");
	text = string.gsub(text, "%s+", " ");
	if text == "" then
		return nil;
	end
	return text;
end

function Resolvers.GetCriteriaAssetsByDescription(criteriaType)
	Resolvers.criteriaAssetsByDescription = Resolvers.criteriaAssetsByDescription or {};
	if Resolvers.criteriaAssetsByDescription[criteriaType] then
		return Resolvers.criteriaAssetsByDescription[criteriaType];
	end

	local byDescription = {};
	for criteriaTreeID, criteriaTree in pairs(CRITERIA_TREE_DATA) do
		local criteria = criteriaTree.criteriaID and CRITERIA_DATA[criteriaTree.criteriaID] or nil;
		if criteria and Resolvers.IsClientRecordableCriteria(criteria) and criteria.type == criteriaType and criteria.asset and criteria.asset ~= 0 then
			local key = Resolvers.NormalizeCriteriaText(Resolvers.GetClientLocaleText("criteriaTrees", criteriaTreeID, "description"));
			if key then
				byDescription[key] = byDescription[key] or {};
				byDescription[key][criteria.asset] = true;
			end
		end
	end

	Resolvers.criteriaAssetsByDescription[criteriaType] = byDescription;
	return byDescription;
end

function Resolvers.RecordGameObjectTextCriteria(title)
	if not title and ItemTextGetItem then
		title = ItemTextGetItem();
	end
	if not title and ItemTextFrameTitleText and ItemTextFrameTitleText.GetText then
		title = ItemTextFrameTitleText:GetText();
	end

	local key = Resolvers.NormalizeCriteriaText(title);
	if not key then
		return false;
	end

	local recorded = false;
	local assets = Resolvers.GetCriteriaAssetsByDescription(CRITERIA_TYPE.USE_GAME_OBJECT)[key];
	if assets then
		for objectID in pairs(assets) do
			recorded = Resolvers.RecordCriteriaProgress(CRITERIA_TYPE.USE_GAME_OBJECT, objectID, 1, { objectID = objectID }, "gameobject-text-" .. tostring(objectID)) or recorded;
		end
	end

	if recorded and Achievements.RefreshCriteriaAchievements then
		Achievements.RefreshCriteriaAchievements(true);
	end
	return recorded;
end

function Resolvers.GetGameObjectIDFromGUID(guid)
	if Private.IsSecret(guid) or type(guid) ~= "string" then
		return nil;
	end

	local objectType, _, _, _, _, objectID = strsplit("-", guid);
	if objectType == "GameObject" then
		return tonumber(objectID);
	end
	return nil;
end

function Resolvers.RecordPlayerSpellcast(unit, _, spellID)
	if Private.IsSecret(unit) or Private.IsSecret(spellID) or (unit and unit ~= "player") or tonumber(spellID) ~= 13262 then
		return false;
	end
	Private.state = Private.state or {};
	Private.state.lastDisenchantCastAt = Resolvers.GetNow();
	return true;
end

function Resolvers.BuildLootItemContext(itemLink)
	local itemID = ExtractItemIDFromLink(itemLink);
	local itemRecord = itemID and ITEM_DATA[itemID] or nil;
	local _, _, itemQuality, itemLevel = API.GetItemInfo(itemLink);
	local hidden = Private.IsSecret(itemQuality) or Private.IsSecret(itemLevel);
	if Private.IsSecret(itemQuality) then
		itemQuality = nil;
	elseif not itemQuality and itemRecord then
		itemQuality = itemRecord.quality;
	end
	if Private.IsSecret(itemLevel) then itemLevel = nil; end
	return {
		itemLink = itemLink,
		itemDataHidden = hidden,
		itemID = itemID,
		itemClass = itemRecord and itemRecord.class,
		itemSubclass = itemRecord and itemRecord.subclass,
		itemQuality = itemQuality,
		itemLevel = itemLevel,
	};
end

function Resolvers.WhenLootItemLoads(ctx, callback)
	if ctx.itemDataHidden or not ctx.itemID or ctx.itemID <= 0 then return; end
	local function retry()
		callback(Resolvers.BuildLootItemContext(ctx.itemLink));
	end
	if Item and Item.CreateFromItemID then
		Item:CreateFromItemID(ctx.itemID):ContinueOnItemLoad(retry);
	else
		C_Timer.After(1, retry);
	end
end

-- One loot window is one catch or disenchant; LOOT_READY and LOOT_OPENED both fire for it, LOOT_CLOSED ends it.
function Resolvers.RecordLootWindowCriteria(event)
	Private.state = Private.state or {};
	local state = Private.state;
	if event == "LOOT_CLOSED" then
		state.lootWindowCounted = nil;
		return false;
	end
	local numSlots = GetNumLootItems();
	numSlots = not Private.IsSecret(numSlots) and tonumber(numSlots) or 0;
	if state.lootWindowCounted or numSlots <= 0 then
		return false;
	end
	local isFishing = IsFishingLoot and IsFishingLoot();
	local fishing = not Private.IsSecret(isFishing) and (isFishing == true or isFishing == 1);
	local disenchantAt = state.lastDisenchantCastAt;
	local disenchant = disenchantAt and disenchantAt ~= state.lastDisenchantAcquisitionAt and Resolvers.GetNow() - disenchantAt <= 10;
	-- Fast loot can clear every slot before LOOT_OPENED.
	if not fishing and not disenchant and event ~= "LOOT_OPENED" then
		return false;
	end
	state.lootWindowCounted = true;
	state.lootWindowSerial = (state.lootWindowSerial or 0) + 1;

	local refreshTypes;
	local lootContexts = {};
	local seenObjectIDs = {};
	for slot = 1, numSlots do
		local itemLink = GetLootSlotLink(slot);
		if not Private.IsSecret(itemLink) and type(itemLink) == "string" then
			lootContexts[#lootContexts + 1] = Resolvers.BuildLootItemContext(itemLink);
		end
		local objectID = Resolvers.GetGameObjectIDFromGUID((GetLootSourceInfo(slot)));
		if objectID and not seenObjectIDs[objectID] then
			seenObjectIDs[objectID] = true;
			if Resolvers.RecordCriteriaProgress(CRITERIA_TYPE.USE_GAME_OBJECT, objectID, 1, { objectID = objectID }, "loot-object-" .. tostring(objectID)) then
				refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.USE_GAME_OBJECT);
			end
			if fishing and Resolvers.RecordCriteriaProgress(CRITERIA_TYPE.CATCH_FISH_IN_POOL, objectID, 1, { objectID = objectID }, "fish-pool-" .. tostring(objectID)) then
				refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.CATCH_FISH_IN_POOL);
			end
		end
	end

	if fishing then
		if Resolvers.RecordCriteriaProgress(CRITERIA_TYPE.GET_LOOT_BY_ACQUISITION, 3, 1, lootContexts[1] or {}, "loot-fishing-" .. tostring(state.lootWindowSerial)) then
			refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.GET_LOOT_BY_ACQUISITION);
		end
	elseif disenchant then
		state.lastDisenchantAcquisitionAt = disenchantAt;
		if Resolvers.RecordCriteriaProgress(CRITERIA_TYPE.GET_LOOT_BY_ACQUISITION, 4, 1, lootContexts[1] or {}, "loot-disenchant-" .. tostring(disenchantAt)) then
			refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.GET_LOOT_BY_ACQUISITION);
		end
	end

	Resolvers.ScheduleCriteriaTypesRefresh(refreshTypes, true, 0.25, "loot");
	return refreshTypes ~= nil;
end

function Resolvers.BuildChatFormatPattern(formatText, rolesByArgument)
	if type(formatText) ~= "string" or formatText == "" then
		return nil;
	end

	local parts = { "^" };
	local captureRoles = {};
	local index = 1;
	local nextArgument = 1;
	while index <= string.len(formatText) do
		local char = string.sub(formatText, index, index);
		if char == "%" then
			local marker = string.sub(formatText, index + 1, index + 1);
			if marker == "%" then
				parts[#parts + 1] = "%%";
				index = index + 2;
			else
				local specIndex = index + 1;
				local positionText = string.match(formatText, "^(%d+)%$", specIndex);
				local argumentIndex;
				if positionText then
					argumentIndex = tonumber(positionText);
					specIndex = specIndex + string.len(positionText) + 1;
				else
					argumentIndex = nextArgument;
					nextArgument = nextArgument + 1;
				end
				while specIndex <= string.len(formatText) do
					local spec = string.sub(formatText, specIndex, specIndex);
					if string.find("diuoxXfFeEgGaAcspq", spec, 1, true) then
						local role = rolesByArgument and rolesByArgument[argumentIndex] or nil;
						if spec == "d" or spec == "i" or spec == "u" then
							parts[#parts + 1] = "([+-]?%d+)";
						elseif spec == "s" then
							parts[#parts + 1] = "(.-)";
						else
							parts[#parts + 1] = "(.+)";
						end
						captureRoles[#captureRoles + 1] = role or false;
						index = specIndex + 1;
						break;
					end
					specIndex = specIndex + 1;
				end
				if specIndex > string.len(formatText) then
					parts[#parts + 1] = Resolvers.EscapeLuaPattern(char);
					index = index + 1;
				end
			end
		else
			parts[#parts + 1] = Resolvers.EscapeLuaPattern(char);
			index = index + 1;
		end
	end
	parts[#parts + 1] = "$";
	return table.concat(parts), captureRoles;
end

function Resolvers.ReadPatternCaptures(captureRoles, ...)
	local values = {};
	local count = select("#", ...);
	for index = 1, count do
		local role = captureRoles and captureRoles[index] or nil;
		if role then
			values[role] = select(index, ...);
		end
	end
	return values;
end

function Resolvers.GetLootRollPatterns()
	if Resolvers.lootRollPatterns then
		return Resolvers.lootRollPatterns;
	end

	local patterns = {};
	local function add(formatText, criteriaType, rolesByArgument, selfRoll, won)
		local pattern, captureRoles = Resolvers.BuildChatFormatPattern(formatText, rolesByArgument);
		if pattern then
			patterns[#patterns + 1] = { pattern = pattern, captureRoles = captureRoles, criteriaType = criteriaType, selfRoll = selfRoll == true, won = won };
		end
	end

	add(_G.LOOT_ROLL_ROLLED_NEED, CRITERIA_TYPE.NEED_ROLL, { [2] = "roll", [3] = "item", [4] = "roller" });
	add(_G.LOOT_ROLL_ROLLED_NEED_ROLE_BONUS, CRITERIA_TYPE.NEED_ROLL, { [1] = "roll", [2] = "item", [3] = "roller" });
	add(_G.LOOT_ROLL_ROLLED_NEED_SELF, CRITERIA_TYPE.NEED_ROLL, { [1] = "roll", [2] = "item" }, true);
	add(_G.LOOT_ROLL_ROLLED_GREED, CRITERIA_TYPE.GREED_ROLL, { [2] = "roll", [3] = "item", [4] = "roller" });
	add(_G.LOOT_ROLL_ROLLED_GREED_SELF, CRITERIA_TYPE.GREED_ROLL, { [1] = "roll", [2] = "item" }, true);
	add(_G.LOOT_ROLL_ROLLED_DE, CRITERIA_TYPE.DISENCHANT_ROLL, { [1] = "roll", [2] = "item", [3] = "roller" });

	-- Condensed winner lines include the roll. Ordinary lines identify the roll by loot history ID.
	for suffix, kind in pairs({ NEED = CRITERIA_TYPE.NEED_ROLL, GREED = CRITERIA_TYPE.GREED_ROLL, NEED_OFF_SPEC = CRITERIA_TYPE.NEED_ROLL }) do
		add(_G["LOOT_ROLL_YOU_WON_NO_SPAM_" .. suffix], kind, { [2] = "first", [3] = "second" }, true, true);
		add(_G["LOOT_ROLL_WON_NO_SPAM_" .. suffix], kind, { [2] = "roller", [3] = "first", [4] = "second" }, false, true);
	end

	add(_G.LOOT_ROLL_YOU_WON, nil, { [2] = "item" }, true, true);
	add(_G.LOOT_ROLL_WON, nil, { [2] = "roller", [3] = "item" }, false, true);
	Resolvers.lootRollPatterns = patterns;
	return patterns;
end

function Resolvers.GetLocalizedSelfNames()
	if Resolvers.localizedSelfNames then
		return Resolvers.localizedSelfNames;
	end
	local names = {};
	local seen = {};
	for _, globalName in ipairs({ "YOU", "UNIT_YOU", "UNIT_YOU_SOURCE", "UNIT_YOU_DEST" }) do
		local value = rawget and rawget(_G, globalName) or _G[globalName];
		if type(value) == "string" and value ~= "" and not seen[value] then
			seen[value] = true;
			names[#names + 1] = value;
		end
	end
	Resolvers.localizedSelfNames = names;
	return names;
end

function Resolvers.IsPlayerNameOrSelf(name)
	if Private.IsSecret(name) or type(name) ~= "string" or name == "" then
		return false;
	end
	for _, selfName in ipairs(Resolvers.GetLocalizedSelfNames()) do
		if name == selfName then
			return true;
		end
	end
	if Private.IsSelfName(name) then
		return true;
	end
	-- Forever: your bare first name only when nobody else in the group shares it.
	return Achievements.IS_FOREVER and Private.IsSelfName(name, true) and not Private.GroupHasOtherFirstName() or false;
end

function Resolvers.ParseLootRollMessage(message)
	if Private.IsSecret(message) or type(message) ~= "string" or message == "" then
		return nil;
	end

	for _, info in ipairs(Resolvers.GetLootRollPatterns()) do
		local captures = Resolvers.ReadPatternCaptures(info.captureRoles, string.match(message, info.pattern));
		-- Era and TBC print the item first, Forever prints the roll first.
		if captures.first and captures.second then
			if tonumber(captures.first) then
				captures.roll, captures.item = captures.first, captures.second;
			else
				captures.item, captures.roll = captures.first, captures.second;
			end
		end
		local rollValue = tonumber(captures.roll);
		if rollValue or (info.won and not info.criteriaType and captures.item) then
			return info.criteriaType, rollValue, captures.item, captures.roller, info.selfRoll, info.won, message:match("|HlootHistory:(%d+)");
		end
	end

	return nil;
end

-- A reload between the roll and the winner clears chat state. Only the exact completed roll can fill the gap.
function Resolvers.GetWinningRollFromHistory(history, itemID, winners)
	local api = C_LootHistory;
	if api and api.GetSortedDropsForEncounter then
		local states = Enum and Enum.EncounterLootDropRollState;
		local drops = api.GetSortedDropsForEncounter(tonumber(history));
		if not states or Private.IsSecret(drops) or type(drops) ~= "table" then return; end
		-- Forever identifies the encounter, not an individual roll. Ignore leaders and ties in progress.
		for _, drop in ipairs(drops) do
			if not Private.IsSecret(drop) and not Private.IsSecret(drop.itemHyperlink) and ExtractItemIDFromLink(drop.itemHyperlink) == itemID then
				local winner = drop.winner;
				if not Private.IsSecret(winner) and winner and not Private.IsSecret(winner.isSelf) and winner.isSelf == true
					and not Private.IsSecret(winner.isWinner) and winner.isWinner == true
					and not Private.IsSecret(winner.roll) and winner.roll == 100
					and not Private.IsSecret(winner.state) and type(winner.state) == "number" then
					local kind;
					if winner.state == states.NeedMainSpec or winner.state == states.NeedOffSpec then kind = CRITERIA_TYPE.NEED_ROLL;
					elseif winner.state == states.Greed then kind = CRITERIA_TYPE.GREED_ROLL; end
					if kind and not (winners and winners[kind]) then return kind, winner.roll; end
				end
			end
		end
		return;
	end
	if not api or not api.GetNumItems or not api.GetItem or not api.GetPlayerInfo then return; end
	local count = api.GetNumItems();
	if Private.IsSecret(count) or type(count) ~= "number" then return; end
	for i = 1, count do
		local id, link, players, done, winner, master = api.GetItem(i);
		if not Private.IsSecret(id) and id == tonumber(history) then
			if Private.IsSecret(link) or ExtractItemIDFromLink(link) ~= itemID
				or Private.IsSecret(done) or done ~= true or Private.IsSecret(master) or master
				or Private.IsSecret(players) or type(players) ~= "number"
				or Private.IsSecret(winner) or type(winner) ~= "number" or winner < 1 or winner > players then return; end
			local _, _, kind, value, won, own = api.GetPlayerInfo(i, winner);
			if Private.IsSecret(own) or own ~= true or Private.IsSecret(won) or won ~= true
				or Private.IsSecret(kind) or type(kind) ~= "number" or Private.IsSecret(value) or type(value) ~= "number" then return; end
			if kind == LOOT_ROLL_TYPE_NEED then return CRITERIA_TYPE.NEED_ROLL, value; end
			if kind == LOOT_ROLL_TYPE_GREED then return CRITERIA_TYPE.GREED_ROLL, value; end
			return;
		end
	end
end

-- A 100 alone is not a win. Greedy can lose to Need, and tied rolls need a winner.
function Resolvers.RecordWinningRoll(roll, loaded)
	local ctx = loaded or Resolvers.BuildLootItemContext(roll.itemText);
	if not ctx.itemQuality or not ctx.itemLevel then
		if not loaded then Resolvers.WhenLootItemLoads(ctx, function(item) Resolvers.RecordWinningRoll(roll, item); end); end
		return false;
	end
	ctx.rollValue, ctx.itemText = roll.value, roll.itemText;
	if not RecordCriteriaEvent(roll.kind, roll.value, ctx) then return false; end
	Resolvers.ScheduleCriteriaTypesRefresh(Resolvers.MarkCriteriaRefreshType(nil, roll.kind), true, 0.25, "loot-roll");
	return true;
end

local function ConfirmWinningRoll(roll)
	if not roll.won or roll.confirmed or not roll.itemID then return false; end
	if not roll.kind then
		roll.kind, roll.value = Resolvers.GetWinningRollFromHistory(roll.history, roll.itemID, roll.winners);
	end
	if roll.value ~= 100 then return false; end
	roll.confirmed = true;
	if roll.winners then
		if roll.winners[roll.kind] then return false; end
		roll.winners[roll.kind] = true;
	end
	return Resolvers.RecordWinningRoll(roll);
end

-- The completed history row can arrive after the personal winner line.
function Resolvers.RecordPendingLootWins()
	local rolls = Private.state.recentLootRollMessages;
	if not rolls then return; end
	local now = Resolvers.GetNow();
	for key, roll in pairs(rolls) do
		if now >= roll.expires then
			rolls[key] = nil;
		elseif roll.won and not roll.kind then
			ConfirmWinningRoll(roll);
		end
	end
end

function Resolvers.RecordLootRollCriteria(message, retried)
	local criteriaType, rollValue, itemText, rollerName, selfRoll, won, history = Resolvers.ParseLootRollMessage(message);
	if not criteriaType and not won then return false; end
	if not selfRoll and not Resolvers.IsPlayerNameOrSelf(rollerName) then
		-- Only a full name stays unambiguous across roster changes.
		if Achievements.IS_FOREVER and not retried then
			local name = Private.NormaliseForeverName(rollerName);
			local own = Private.UnitFullName("player");
			if name and name:find(" ", 1, true) and (not own or not own:find(" ", 1, true)) then
				C_Timer.After(1, function() Resolvers.RecordLootRollCriteria(message, true); end);
			end
		end
		return false;
	end

	local itemID = ExtractItemIDFromLink(itemText);
	local historyKey = history and itemID and history .. ":" .. itemID;
	if not historyKey and not criteriaType then return false; end
	local key = historyKey or tostring(criteriaType) .. ":" .. tostring(rollValue) .. ":" .. tostring(itemText or "");
	local now = Resolvers.GetNow();
	local rolls = Private.state.recentLootRollMessages or {};
	Private.state.recentLootRollMessages = rolls;
	for id, entry in pairs(rolls) do
		if now >= entry.expires then rolls[id] = nil; end
	end
	local roll = rolls[key] or { expires = now + (historyKey and 10 or 2) };
	rolls[key] = roll;
	if historyKey and C_LootHistory and C_LootHistory.GetSortedDropsForEncounter then
		-- An encounter may drop the same item twice. Share only confirmed wins with the history lookup.
		roll.winners = roll.winners or {};
		if criteriaType then
			key = key .. ":" .. criteriaType .. ":" .. rollValue;
			roll = rolls[key] or { expires = roll.expires, winners = roll.winners };
		elseif roll.confirmed then
			roll = { expires = roll.expires, winners = roll.winners };
		end
		rolls[key] = roll;
	end
	local recorded = false;
	if criteriaType and roll.kind and (roll.kind ~= criteriaType or roll.value ~= rollValue) then return false; end
	if criteriaType and not roll.kind then
		roll.kind, roll.value, roll.itemText = criteriaType, rollValue, itemText;
		recorded = Resolvers.IncrementCriteriaAssetProgress(criteriaType, rollValue, 1, nil, GetProgressCharacterName());
	end
	if won then
		roll.won, roll.history, roll.itemID, roll.itemText = true, history, itemID, itemText;
	end
	return ConfirmWinningRoll(roll) or recorded;
end

function Resolvers.GetSelfLootPatterns()
	if Resolvers.selfLootPatterns then
		return Resolvers.selfLootPatterns;
	end

	local patterns = {};
	for _, info in ipairs({
		{ "LOOT_ITEM_SELF_MULTIPLE", true },
		{ "LOOT_ITEM_SELF", true },
		{ "LOOT_ITEM_BONUS_ROLL_SELF_MULTIPLE", true },
		{ "LOOT_ITEM_BONUS_ROLL_SELF", true },
		{ "LOOT_ITEM_PUSHED_SELF_MULTIPLE", false },
		{ "LOOT_ITEM_PUSHED_SELF", false },
		{ "LOOT_ITEM_CREATED_SELF_MULTIPLE", false },
		{ "LOOT_ITEM_CREATED_SELF", false },
	}) do
		local pattern, captureRoles = Resolvers.BuildChatFormatPattern(_G[info[1]], { [1] = "item", [2] = "count" });
		if pattern then
			patterns[#patterns + 1] = { pattern = pattern, captureRoles = captureRoles, looted = info[2] };
		end
	end
	Resolvers.selfLootPatterns = patterns;
	return patterns;
end

-- Item text of the player's own loot, receive or create line, whether it was looted, and the stack count.
function Resolvers.ParseSelfLootMessage(message)
	if Private.IsSecret(message) or type(message) ~= "string" or message == "" then
		return nil;
	end
	for _, info in ipairs(Resolvers.GetSelfLootPatterns()) do
		local captures = Resolvers.ReadPatternCaptures(info.captureRoles, string.match(message, info.pattern));
		if captures.item then
			return captures.item, info.looted, tonumber(captures.count);
		end
	end
	return nil;
end

function Resolvers.GetLootItemCriteriaItems()
	if not Resolvers.lootItemCriteriaItems then
		local itemIDs = {};
		for _, criteria in pairs(CRITERIA_DATA) do
			if criteria.type == CRITERIA_TYPE.LOOT_ITEM and (tonumber(criteria.asset) or 0) ~= 0 then
				itemIDs[criteria.asset] = true;
			end
		end
		Resolvers.lootItemCriteriaItems = itemIDs;
	end
	return Resolvers.lootItemCriteriaItems;
end

-- Specific-item LOOT_ITEM criteria read this per-item record: your own loot lines plus the one-time backfills.
function Resolvers.RecordLootedItem(itemID, count)
	if not itemID or not Resolvers.GetLootItemCriteriaItems()[itemID] then
		return false;
	end
	return Resolvers.IncrementCriteriaAssetProgress(CRITERIA_TYPE.LOOT_ITEM, itemID, math.max(1, count or 1), nil, GetProgressCharacterName());
end

function Resolvers.TopUpLootedItems(countOwned, itemIDs, done)
	local checked = false;
	for itemID in pairs(itemIDs) do
		local owned = countOwned(itemID);
		if not Private.IsSecret(owned) and type(owned) == "number" and owned >= 0 then
			local progress = Resolvers.GetSavedCriteriaAssetProgress(CRITERIA_TYPE.LOOT_ITEM, itemID)[CRITERIA_TYPE.LOOT_ITEM];
			local saved = progress and progress[itemID] and tonumber(progress[itemID].quantity) or 0;
			if owned > saved then
				Resolvers.IncrementCriteriaAssetProgress(CRITERIA_TYPE.LOOT_ITEM, itemID, owned - saved, nil, GetProgressCharacterName());
			end
			if done then done[itemID] = true; end
			checked = true;
		end
	end
	return checked;
end

-- Items in the loaded data this character has not backfilled yet; a 1.2.2 flag stands for every item.
function Resolvers.GetPendingLootedItems(doneKey, legacyKey)
	local done = AchievementsCharacterDB[doneKey];
	if type(done) ~= "table" then
		done = {};
		if AchievementsCharacterDB[legacyKey] == true then
			for itemID in pairs(Resolvers.GetLootItemCriteriaItems()) do
				done[itemID] = true;
			end
		end
		AchievementsCharacterDB[doneKey] = done;
	end
	local pending;
	for itemID in pairs(Resolvers.GetLootItemCriteriaItems()) do
		if not done[itemID] then
			pending = pending or {};
			pending[itemID] = true;
		end
	end
	return pending, done;
end

function Resolvers.GetEquippedBagInfo(bagID)
	local inventorySlot = C_Container.ContainerIDToInventoryID and C_Container.ContainerIDToInventoryID(bagID);
	if Private.IsSecret(inventorySlot) then return inventorySlot; end
	return inventorySlot and GetInventoryItemID("player", inventorySlot), C_Container.GetContainerNumSlots(bagID);
end

-- Right after login the bags can read as empty; an equipped bag reports its slots once its contents are known.
function Resolvers.BagContentsLoaded()
	local backpackSlots = C_Container.GetContainerNumSlots(0);
	if Private.IsSecret(backpackSlots) or (tonumber(backpackSlots) or 0) <= 0 then
		return false;
	end
	for bagID = 1, NUM_BAG_SLOTS or 4 do
		local bagItemID, bagSlots = Resolvers.GetEquippedBagInfo(bagID);
		if Private.IsSecret(bagItemID) or Private.IsSecret(bagSlots) or (bagItemID and (tonumber(bagSlots) or 0) <= 0) then
			return false;
		end
	end
	return true;
end

-- A bag slot that read empty at the first scan and holds a loaded bag within 10 s of it gets one more top-up.
function Resolvers.TopUpLateBags()
	local late = Resolvers.lootItemLateBags;
	if not late or Resolvers.GetNow() - late.at > 10 then
		Resolvers.lootItemLateBags = nil;
		return;
	end
	local appeared = {};
	for bagID in pairs(late.bags) do
		local bagItemID, bagSlots = Resolvers.GetEquippedBagInfo(bagID);
		if not Private.IsSecret(bagItemID) and bagItemID and not Private.IsSecret(bagSlots) and (tonumber(bagSlots) or 0) > 0 then
			appeared[#appeared + 1] = bagID;
		end
	end
	if #appeared == 0 or not Resolvers.BagContentsLoaded() then
		return;
	end
	for _, bagID in ipairs(appeared) do
		late.bags[bagID] = nil;
	end
	-- Reopen these items for the regular scan so a restricted count stays pending.
	for itemID in pairs(late.items) do
		AchievementsCharacterDB.lootItemBackfilled[itemID] = nil;
	end
end

-- Once per item and character, after BAG_UPDATE_DELAYED or a UI reload: copies owned then (bags, bank, equipped) count as looted.
function Resolvers.BackfillLootedItems(bagsLoaded)
	if bagsLoaded then
		Resolvers.lootItemBagsLoaded = true;
	end
	Resolvers.TopUpLateBags();
	local pending, done = Resolvers.GetPendingLootedItems("lootItemBackfilled", "lootItemBackfill");
	if not pending or not Resolvers.lootItemBagsLoaded or not Resolvers.BagContentsLoaded() then
		return false;
	end
	if not Resolvers.TopUpLootedItems(GetOwnedItemCount, pending, done) then
		return false;
	end
	AchievementsCharacterDB.lootItemBackfill = true;

	-- Retries for hidden counts must keep the original bag window and item set.
	if Resolvers.lootItemBagsScanned then return true; end
	Resolvers.lootItemBagsScanned = true;
	local emptyBags = {};
	for bagID = 1, NUM_BAG_SLOTS or 4 do
		local bagItemID = Resolvers.GetEquippedBagInfo(bagID);
		if not Private.IsSecret(bagItemID) and not bagItemID then
			emptyBags[bagID] = true;
		end
	end
	Resolvers.lootItemLateBags = next(emptyBags) and { at = Resolvers.GetNow(), bags = emptyBags, items = pending } or nil;
	return true;
end

-- A loot line can arrive after its bag update: scanning 1 s after the last one keeps that copy from counting twice.
function Resolvers.ScheduleLootedItemBackfill()
	Resolvers.lootItemBagsLoaded = true;
	if not Resolvers.lootItemLateBags and not Resolvers.GetPendingLootedItems("lootItemBackfilled", "lootItemBackfill") then
		return false;
	end
	local token = (Resolvers.lootItemBackfillToken or 0) + 1;
	Resolvers.lootItemBackfillToken = token;
	C_Timer.After(1, function()
		if Resolvers.lootItemBackfillToken ~= token then
			return;
		end
		if Achievements.ClearCharacterScanCache then
			Achievements.ClearCharacterScanCache("items");
		end
		if Resolvers.BackfillLootedItems() and Achievements.ScheduleCriteriaRefresh then
			Achievements.ScheduleCriteriaRefresh(true, 0.35, "loot-backfill");
		end
	end);
	return true;
end

-- Once per item and character, on the first bank visit, in case the bank could not be read at the first backfill.
function Resolvers.BackfillBankLootedItems()
	if not (C_Item and C_Item.GetItemCount) then
		return false;
	end
	local pending, done = Resolvers.GetPendingLootedItems("lootItemBankBackfilled", "lootItemBankBackfill");
	if not pending then
		return false;
	end
	local checked = Resolvers.TopUpLootedItems(function(itemID)
		local withBank, withoutBank = C_Item.GetItemCount(itemID, true), C_Item.GetItemCount(itemID);
		if Private.IsSecret(withBank) or Private.IsSecret(withoutBank)
			or type(withBank) ~= "number" or type(withoutBank) ~= "number" then
			return nil;
		end
		return withBank - withoutBank;
	end, pending, done);
	if not checked then return false; end
	AchievementsCharacterDB.lootItemBankBackfill = true;
	return true;
end

function Resolvers.RecordLootAcquisitionCriteria(message)
	if Private.IsSecret(message) then
		return false;
	end
	local recorded = Resolvers.RecordLootRollCriteria(message);
	local refreshTypes;
	local itemText, looted, count = Resolvers.ParseSelfLootMessage(message);
	if itemText then
		for itemLink in string.gmatch(itemText, "|Hitem:[^|]+|h%[[^%]]+%]|h") do
			local ctx = Resolvers.BuildLootItemContext(itemLink);
			if Resolvers.RecordCriteriaProgress(CRITERIA_TYPE.ACQUIRE_ITEM, 0, 1, ctx, "acquire-item-any-" .. itemLink) then
				refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.ACQUIRE_ITEM);
			end
			if looted then
				if Resolvers.RecordCriteriaProgress(CRITERIA_TYPE.LOOT_ITEM, 0, 1, ctx, "loot-item-any-" .. itemLink) then
					refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.LOOT_ITEM);
				end
				if Resolvers.RecordLootedItem(ctx.itemID, count) then
					refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.LOOT_ITEM);
				end
				if Resolvers.RecordCriteriaProgress(CRITERIA_TYPE.LOOT_ANY_ITEM, 0, 1, ctx, "loot-any-item-" .. itemLink) then
					refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.LOOT_ANY_ITEM);
				end
			end
			if Resolvers.RecordCriteriaProgress(CRITERIA_TYPE.OBTAIN_ANY_ITEM, 0, 1, ctx, "obtain-any-item-" .. itemLink) then
				refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.OBTAIN_ANY_ITEM);
			end
			-- The item count is already recorded. Retry only the quality filters on a cache miss.
			if not ctx.itemQuality then
				Resolvers.WhenLootItemLoads(ctx, function(item)
					if not item.itemQuality then return; end
					local changed;
					if looted and RecordCriteriaEvent(CRITERIA_TYPE.LOOT_ANY_ITEM, 0, item) then
						changed = Resolvers.MarkCriteriaRefreshType(changed, CRITERIA_TYPE.LOOT_ANY_ITEM);
					end
					if RecordCriteriaEvent(CRITERIA_TYPE.OBTAIN_ANY_ITEM, 0, item) then
						changed = Resolvers.MarkCriteriaRefreshType(changed, CRITERIA_TYPE.OBTAIN_ANY_ITEM);
					end
					Resolvers.ScheduleCriteriaTypesRefresh(changed, true, 0.25, "loot-quality");
				end);
			end
		end
	end

	Resolvers.ScheduleCriteriaTypesRefresh(refreshTypes, true, 0.25, "loot");
	return recorded or refreshTypes ~= nil;
end

function Resolvers.RecordMoneyCriteria(criteriaType, amount, source)
	amount = tonumber(amount) or 0;
	if amount <= 0 then
		return false;
	end
	local recorded = Resolvers.RecordCriteriaProgress(criteriaType, 0, amount, { money = amount }, source or ("money-" .. tostring(criteriaType)));
	if recorded then
		Resolvers.ScheduleCriteriaTypesRefresh(Resolvers.MarkCriteriaRefreshType(nil, criteriaType), true, 0.25, source or ("money-" .. tostring(criteriaType)));
	end
	return recorded;
end

function Resolvers.GetEconomySeenTable(name)
	AchievementsCharacterDB = AchievementsCharacterDB or {};
	AchievementsCharacterDB.economySeen = AchievementsCharacterDB.economySeen or {};
	AchievementsCharacterDB.economySeen[name] = AchievementsCharacterDB.economySeen[name] or {};
	return AchievementsCharacterDB.economySeen[name];
end

function Resolvers.GetCoinAmountPatterns()
	if Resolvers.coinAmountPatterns then
		return Resolvers.coinAmountPatterns;
	end

	local patterns = {};
	local seen = {};
	local function addPattern(pattern, multiplier)
		if pattern and not seen[pattern] then
			seen[pattern] = true;
			table.insert(patterns, { pattern = pattern, multiplier = multiplier });
		end
	end
	local function addFormat(formatText, multiplier)
		local pattern = Resolvers.BuildChatFormatPattern(formatText);
		if pattern then
			pattern = string.gsub(pattern, "^%^", "");
			pattern = string.gsub(pattern, "%$$", "");
			addPattern(pattern, multiplier);
		end
	end

	addFormat(_G.GOLD_AMOUNT, 10000);
	addFormat(_G.GOLD_AMOUNT_TEXTURE, 10000);
	addFormat(_G.GOLD_AMOUNT_TEXTURE_STRING, 10000);
	addFormat(_G.SILVER_AMOUNT, 100);
	addFormat(_G.SILVER_AMOUNT_TEXTURE, 100);
	addFormat(_G.COPPER_AMOUNT, 1);
	addFormat(_G.COPPER_AMOUNT_TEXTURE, 1);

	Resolvers.coinAmountPatterns = patterns;
	return patterns;
end

function Resolvers.ParseCoinAmountValue(value)
	if value == nil then
		return 0;
	end
	local normalized = string.gsub(tostring(value), "[^%d+-]", "");
	return tonumber(normalized) or 0;
end

function Resolvers.ParseMoneyString(message)
	if type(message) ~= "string" or message == "" then
		return 0;
	end
	local total = 0;
	for _, info in ipairs(Resolvers.GetCoinAmountPatterns()) do
		for value in string.gmatch(message, info.pattern) do
			total = total + (Resolvers.ParseCoinAmountValue(value) * info.multiplier);
		end
	end
	return total;
end

function Resolvers.RecordMoneyChatCriteria(message)
	local amount = Resolvers.ParseMoneyString(message);
	if amount <= 0 then
		return false;
	end
	return Resolvers.RecordMoneyCriteria(CRITERIA_TYPE.MONEY_LOOTED_FROM_CREATURES, amount, "loot-money-chat");
end

function Resolvers.GetInboxHeader(index)
	if C_Mail and C_Mail.GetInboxHeaderInfo then
		local ok, info = pcall(C_Mail.GetInboxHeaderInfo, index);
		if ok and type(info) == "table" then
			return {
				mailID = info.mailID or info.id,
				sender = info.sender,
				subject = info.subject,
				money = tonumber(info.money) or 0,
				hasItem = info.hasItem,
			};
		end
	end
	local _, _, sender, subject, money, _, _, hasItem = GetInboxHeaderInfo(index);
	return {
		mailID = nil,
		sender = sender,
		subject = subject,
		money = tonumber(money) or 0,
		hasItem = hasItem,
	};
end

function Resolvers.GetInboxInvoice(index)
	local ok, invoiceType, itemName, playerName, bid, buyout, deposit, consignment = pcall(GetInboxInvoiceInfo, index);
	if not ok or not invoiceType then
		return nil;
	end
	return {
		invoiceType = tostring(invoiceType),
		itemName = itemName,
		playerName = playerName,
		bid = tonumber(bid) or 0,
		buyout = tonumber(buyout) or 0,
		deposit = tonumber(deposit) or 0,
		consignment = tonumber(consignment) or 0,
	};
end

function Resolvers.BuildAuctionInvoiceKey(header, invoice)
	if header and header.mailID then
		return "mail:" .. tostring(header.mailID);
	end
	return table.concat({
		"invoice",
		tostring(invoice and invoice.invoiceType or ""),
		tostring(header and header.sender or ""),
		tostring(header and header.subject or ""),
		tostring(invoice and invoice.itemName or ""),
		tostring(invoice and invoice.playerName or ""),
		tostring(header and header.money or 0),
		tostring(invoice and invoice.bid or 0),
		tostring(invoice and invoice.buyout or 0),
	}, ":");
end

function Resolvers.RecordAuctionInvoiceInfo(header, invoice, count)
	if not invoice or not invoice.invoiceType then
		return false;
	end
	count = tonumber(count) or 1;
	if count <= 0 then
		return false;
	end

	local invoiceType = string.lower(invoice.invoiceType);
	local recorded = false;
	if string.find(invoiceType, "seller", 1, true) then
		local amount = tonumber(header and header.money) or 0;
		if amount <= 0 then
			amount = math.max(tonumber(invoice.bid) or 0, tonumber(invoice.buyout) or 0);
		end
		if amount > 0 then
			recorded = Resolvers.RecordMoneyCriteria(CRITERIA_TYPE.MONEY_EARNED_FROM_AUCTIONS, amount * count, "auction-seller-mail") or recorded;
			recorded = Resolvers.SetCriteriaAssetProgressMax(CRITERIA_TYPE.HIGHEST_ITEM_SOLD_VALUE, 0, amount, GetProgressCharacterName()) or recorded;
		end
	elseif string.find(invoiceType, "buyer", 1, true) then
		recorded = Resolvers.RecordCriteriaProgress(CRITERIA_TYPE.AUCTIONS_WON, 0, count, {
			itemName = invoice.itemName,
		}, "auction-buyer-mail") or recorded;
	end

	if recorded and Achievements.RefreshCriteriaAchievements then
		Achievements.RefreshCriteriaAchievements(true);
	end
	return recorded;
end

function Resolvers.RecordMailboxAuctionCriteria(index)
	local entries = {};
	local function collect(mailIndex)
		local header = Resolvers.GetInboxHeader(mailIndex);
		local invoice = Resolvers.GetInboxInvoice(mailIndex);
		if not invoice then
			return;
		end
		local key = Resolvers.BuildAuctionInvoiceKey(header, invoice);
		entries[key] = entries[key] or { header = header, invoice = invoice, count = 0 };
		entries[key].count = entries[key].count + 1;
	end

	if index then
		collect(index);
	else
		local inboxCount = tonumber((GetInboxNumItems())) or 0;
		for mailIndex = 1, inboxCount do
			collect(mailIndex);
		end
	end

	local seen = Resolvers.GetEconomySeenTable("auctionInvoices");
	local recorded = false;
	for key, entry in pairs(entries) do
		local previous = tonumber(seen[key]) or 0;
		if entry.count > previous then
			recorded = Resolvers.RecordAuctionInvoiceInfo(entry.header, entry.invoice, entry.count - previous) or recorded;
			seen[key] = entry.count;
		end
	end
	return recorded;
end

function Resolvers.RecordVendorItemSale(bagID, slotID)
	if not MerchantFrame or not MerchantFrame.IsShown or not MerchantFrame:IsShown() then
		return false;
	end
	local itemID = GetContainerItemIDCompat(bagID, slotID);
	if Private.IsSecret(itemID) or not itemID then return false; end
	local quantity = GetContainerItemCountCompat(bagID, slotID);
	if not quantity then return false; end
	local vendorPrice = 0;
	local sellPrice = select(11, API.GetItemInfo(itemID));
	vendorPrice = tonumber(sellPrice) or 0;
	if vendorPrice <= 0 then
		return false;
	end
	local recorded = Resolvers.RecordCriteriaProgress(CRITERIA_TYPE.SELL_ITEMS_TO_VENDORS, 0, quantity, {
		itemID = itemID,
		quantity = quantity,
		money = vendorPrice * quantity,
	}, "vendor-sale-" .. tostring(itemID));
	if recorded and Achievements.RefreshCriteriaAchievements then
		Achievements.RefreshCriteriaAchievements(true);
	end
	return recorded;
end

function Resolvers.RecordTaxiMoneySpent(nodeID)
	local cost = TaxiNodeCost and TaxiNodeCost(nodeID) or 0;
	return Resolvers.RecordMoneyCriteria(CRITERIA_TYPE.MONEY_SPENT_ON_TAXIS, cost, "taxi-money");
end

function Resolvers.RecordPostageMoneySpent()
	local cost = GetSendMailPrice() or 0;
	return Resolvers.RecordMoneyCriteria(CRITERIA_TYPE.MONEY_SPENT_ON_POSTAGE, cost, "postage-money");
end

function Resolvers.RecordRespecCriteria()
	local recorded = Resolvers.RecordCriteriaProgress(CRITERIA_TYPE.TOTAL_RESPECS, 0, 1, {}, "total-respecs");
	local cost = GetTalentResetCost and GetTalentResetCost() or 0;
	recorded = Resolvers.RecordMoneyCriteria(CRITERIA_TYPE.MONEY_SPENT_ON_RESPECS, cost, "respec-money") or recorded;
	if recorded and Achievements.RefreshCriteriaAchievements then
		Achievements.RefreshCriteriaAchievements(true);
	end
	return recorded;
end

function Resolvers.RecordAuctionPosted()
	return Resolvers.RecordSimpleCriteria(CRITERIA_TYPE.AUCTION_ITEMS_POSTED, "auction-posted");
end

function Resolvers.RecordAuctionBid(bidAmount)
	bidAmount = tonumber(bidAmount) or 0;
	if bidAmount <= 0 then
		return false;
	end
	local recorded = Resolvers.SetCriteriaAssetProgressMax(CRITERIA_TYPE.HIGHEST_AUCTION_BID, 0, bidAmount, GetProgressCharacterName());
	if recorded and Achievements.RefreshCriteriaAchievements then
		Achievements.RefreshCriteriaAchievements(true);
	end
	return recorded;
end

function Resolvers.GetBarberShopCost()
	if GetBarberShopTotalCost then
		return tonumber(GetBarberShopTotalCost()) or 0;
	end
	if C_BarberShop and C_BarberShop.GetCurrentCost then
		local ok, cost = pcall(C_BarberShop.GetCurrentCost);
		if ok then
			return tonumber(cost) or 0;
		end
	end
	return 0;
end

function Resolvers.SetCriteriaAssetProgressMax(criteriaType, assetID, quantity, characterName)
	criteriaType = tonumber(criteriaType);
	assetID = tonumber(assetID) or 0;
	quantity = tonumber(quantity) or 0;
	if not criteriaType or quantity <= 0 then
		return false;
	end

	local criteriaAssetProgress = Resolvers.GetSavedCriteriaAssetProgress(criteriaType, assetID);
	criteriaAssetProgress[criteriaType] = criteriaAssetProgress[criteriaType] or {};
	local progress = criteriaAssetProgress[criteriaType][assetID] or {};
	if (progress.quantity or 0) >= quantity then
		return false;
	end
	progress.quantity = quantity;
	progress.completed = progress.completed == true;
	progress.character = nil;
	if Private.SealSavedRecord then
		Private.SealSavedRecord(progress, "criteriaAsset", tostring(criteriaType) .. ":" .. tostring(assetID), Resolvers.CriteriaAssetUsesAccountProgress(criteriaType, assetID), "quantity", "completed");
	end
	criteriaAssetProgress[criteriaType][assetID] = progress;
	return true;
end

function Resolvers.ResolveBankSlotsPurchased(context)
	local requiredQuantity = context.requiredQuantity or GetRequiredQuantity(context.criteriaTree);
	local bankSlots = API.GetNumBankSlots();
	local quantity = tonumber(bankSlots) or 0;
	quantity = ApplySavedProgressQuantity(context, quantity, requiredQuantity);
	return BuildResult(quantity >= requiredQuantity, quantity, requiredQuantity, nil, "bank-slots");
end

function Resolvers.ResolveMostMoneyOwned(context)
	local requiredQuantity = context.requiredQuantity or GetRequiredQuantity(context.criteriaTree);
	local quantity = GetMoney();
	quantity = ApplySavedProgressQuantity(context, quantity, requiredQuantity);
	return BuildResult(quantity >= requiredQuantity, quantity, requiredQuantity, nil, "money-owned");
end

function Resolvers.ResolveAchievementPoints(context)
	local requiredQuantity = context.requiredQuantity or GetRequiredQuantity(context.criteriaTree);
	if Achievements.GetTotalAchievementPoints then
		local quantity = tonumber(Achievements.GetTotalAchievementPoints()) or 0;
		return BuildResult(quantity >= requiredQuantity, quantity, requiredQuantity, nil, "achievement-points");
	end
	return ResolveSavedProgress(context);
end

function Resolvers.ResolveHonorableKills(context)
	local requiredQuantity = context.requiredQuantity or GetRequiredQuantity(context.criteriaTree);
	local lifetimeKills = tonumber((GetPVPLifetimeStats())) or 0;
	lifetimeKills = ApplySavedProgressQuantity(context, lifetimeKills, requiredQuantity);
	return BuildResult(lifetimeKills >= requiredQuantity, lifetimeKills, requiredQuantity, nil, "honorable-kills");
end

function Resolvers.RetryInstanceRun()
	local pending = Resolvers.pendingInstanceRun;
	if pending and Resolvers.RecordInstanceRun(false, pending) then
		Resolvers.ScheduleCriteriaTypesRefresh(CRITERIA_TYPE.RUN_INSTANCE_WITH_MAX_PLAYERS, false, 0.15, "instance-run");
	end
end

function Resolvers.RecordInstanceRun(resuming, pending)
	Private.state = Private.state or {};
	local state = Private.state;
	if not pending then Resolvers.pendingInstanceRun = nil; end
	if resuming then state.resumingInstance = true; end
	local instanceType, instanceMapID, maxPlayers = Resolvers.GetKnownInstance();
	if not instanceType then return false; end
	if instanceType ~= "party" and instanceType ~= "raid" then
		Resolvers.pendingInstanceRun = nil;
		state.lastInstanceRunKey, state.resumingInstance, state.encounterDefeats = nil, nil, nil;
		return false;
	end
	if not instanceMapID or instanceMapID <= 0 then return false; end
	if pending and (pending.kind ~= instanceType or pending.mapID ~= instanceMapID) then
		Resolvers.pendingInstanceRun, state.resumingInstance = nil, nil;
		return false;
	end
	if state.resumingInstance == true then state.resumingInstance = instanceMapID; end
	maxPlayers = not Private.IsSecret(maxPlayers) and tonumber(maxPlayers) or nil;
	if not maxPlayers or maxPlayers <= 0 then
		-- The instance can report zero slots until the frame after world entry.
		if not pending then
			pending = { kind = instanceType, mapID = instanceMapID };
			Resolvers.pendingInstanceRun = pending;
			for _, delay in ipairs({ 0, 0.4, 2 }) do
				C_Timer.After(delay, function()
					if Resolvers.pendingInstanceRun ~= pending then return; end
					Resolvers.RetryInstanceRun();
					if delay == 2 then Resolvers.pendingInstanceRun = nil; end
				end);
			end
		end
		return false;
	end

	Resolvers.pendingInstanceRun = nil;
	local key = tostring(instanceMapID) .. ":" .. tostring(maxPlayers);
	local sameRun = state.resumingInstance == instanceMapID or state.lastInstanceRunKey == key;
	state.lastInstanceRunKey, state.resumingInstance = key, nil;
	if sameRun then return false; end
	state.encounterDefeats = nil;
	return Resolvers.RecordCriteriaProgress(CRITERIA_TYPE.RUN_INSTANCE_WITH_MAX_PLAYERS, maxPlayers, 1, { mapID = instanceMapID, zoneAreaID = instanceMapID }, "run-instance-" .. key);
end

function Resolvers.RecordEncounterDefeat(encounterID, success)
	if Private.IsSecret(encounterID) or Private.IsSecret(success) then return false; end
	encounterID = tonumber(encounterID);
	if not encounterID or encounterID <= 0 or (success ~= true and tonumber(success) ~= 1) then
		return false;
	end

	-- BOSS_KILL and ENCOUNTER_END can report the same victory in either order.
	Private.state = Private.state or {};
	Private.state.encounterDefeats = Private.state.encounterDefeats or {};
	local defeats, now = Private.state.encounterDefeats, GetTime();
	if defeats[encounterID] and now - defeats[encounterID] < 3 then return false; end
	defeats[encounterID] = now;

	local ctx = {
		encounterID = encounterID,
		mapID = GetCurrentMapID(),
		zoneAreaID = GetCurrentZoneAreaID and GetCurrentZoneAreaID() or nil,
		sourceRaceID = GetPlayerRaceID and GetPlayerRaceID() or nil,
	};
	local recorded = Resolvers.RecordCriteriaProgress(CRITERIA_TYPE.DEFEAT_ENCOUNTER, encounterID, 1, ctx, "defeat-encounter-" .. tostring(encounterID));
	recorded = Resolvers.RecordCriteriaProgress(CRITERIA_TYPE.DEFEAT_ENCOUNTER_WHILE_ELIGIBLE_FOR_LOOT, encounterID, 1, ctx, "defeat-loot-encounter-" .. tostring(encounterID)) or recorded;
	if recorded and Achievements.RefreshCriteriaAchievements then
		Achievements.RefreshCriteriaAchievements(true);
	end
	return recorded;
end

function Resolvers.RecordPlayerMoneySnapshot()
	return Resolvers.SetCriteriaAssetProgressMax(CRITERIA_TYPE.MOST_MONEY_OWNED, 0, GetMoney(), GetProgressCharacterName());
end

function Resolvers.RecordSimpleCriteria(criteriaType, dedupeKey)
	local recorded = Resolvers.RecordCriteriaProgress(criteriaType, 0, 1, {}, dedupeKey);
	if recorded and Achievements.RefreshCriteriaAchievements then
		Achievements.RefreshCriteriaAchievements(true);
	end
	return recorded;
end

function Resolvers.BackfillCurrentState(isReloadingUi, isInitialLogin)
	Private.state = Private.state or {};
	if Private.state.currentStateBackfillRunning then
		return false;
	end
	Private.state.currentStateBackfillRunning = true;

	if Achievements.BeginSilentBackfill then
		Achievements.BeginSilentBackfill();
	end

	local ok, recordedOrError = pcall(function()
		local recorded = false;
		if Achievements.ClearQuestCompletionCache then Achievements.ClearQuestCompletionCache(); end
		if Achievements.ClearExplorationCache then Achievements.ClearExplorationCache(); end
		if Achievements.ClearCharacterScanCache then Achievements.ClearCharacterScanCache(); end

		Resolvers.BackfillLootedItems(isReloadingUi);
		recorded = Resolvers.RecordLoginCriteria() or recorded;
		recorded = RecordBattlegroundParticipation(isReloadingUi, isInitialLogin) or recorded;
		recorded = Resolvers.RecordArenaParticipation(isReloadingUi, isInitialLogin) or recorded;
		recorded = Resolvers.RecordInstanceRun(isReloadingUi or isInitialLogin) or recorded;
		recorded = Resolvers.RecordPlayerAuraCriteria("player") or recorded;
		Resolvers.RecordEquippedItemSlot();
		recorded = Resolvers.RecordWorldStateScan() or recorded;
		recorded = Resolvers.RecordDailyQuestResetCheck() or recorded;
		recorded = Resolvers.RecordCurrencyScan() or recorded;
		recorded = Resolvers.RecordPlayerMoneySnapshot() or recorded;
		recorded = Resolvers.RecordMailboxAuctionCriteria() or recorded;

		if Achievements.RefreshCriteriaAchievements then
			Achievements.RefreshCriteriaAchievements(false);
		end
		if Achievements.WatchFrame_Update then
			Achievements.WatchFrame_Update();
		end

		return recorded;
	end);

	if Achievements.EndSilentBackfill then
		Achievements.EndSilentBackfill();
	end
	Private.state.lastCurrentStateBackfillAt = Resolvers.GetNow();
	Private.state.currentStateBackfillRunning = nil;
	if not ok then
		error(recordedOrError);
	end
	return recordedOrError;
end

function Resolvers.RecordBarberShopCriteria()
	local recorded = Resolvers.RecordSimpleCriteria(CRITERIA_TYPE.GOT_HAIRCUT, "barber-shop");
	recorded = Resolvers.RecordMoneyCriteria(CRITERIA_TYPE.MONEY_SPENT_AT_BARBER, Resolvers.GetBarberShopCost(), "barber-money") or recorded;
	return recorded;
end

function Resolvers.HookSimpleActionCriteria()
	if Resolvers.simpleActionHooksInstalled then
		return Resolvers.simpleActionHooksInstalled;
	end

	Resolvers.simpleActionHooksInstalled = true;
	Resolvers.HookGlobalFunction("StartDuel", Resolvers.RecordDuelStarted);
	Resolvers.HookGlobalFunction("RollOnLoot", function(_, rollType)
		if rollType == 1 then
			Resolvers.RecordSimpleCriteria(CRITERIA_TYPE.ROLL_ANY_NEED, "roll-need");
		elseif rollType == 2 then
			Resolvers.RecordSimpleCriteria(CRITERIA_TYPE.ROLL_ANY_GREED, "roll-greed");
		elseif rollType == 3 then
			Resolvers.RecordSimpleCriteria(CRITERIA_TYPE.ROLL_ANY_DISENCHANT, "roll-disenchant");
		end
	end);
	if not Resolvers.HookGlobalFunction("AbandonQuest", function()
		Resolvers.RecordSimpleCriteria(CRITERIA_TYPE.ABANDON_ANY_QUEST, "abandon-quest");
	end) then
		Resolvers.HookTableFunction(C_QuestLog, "AbandonQuest", function()
			Resolvers.RecordSimpleCriteria(CRITERIA_TYPE.ABANDON_ANY_QUEST, "abandon-quest");
		end);
	end
	Resolvers.HookGlobalFunction("TakeTaxiNode", function(nodeID)
		Resolvers.RecordTaxiMoneySpent(nodeID);
		Resolvers.RecordSimpleCriteria(CRITERIA_TYPE.BUY_TAXI, "buy-taxi");
	end);
	Resolvers.HookGlobalFunction("SendMail", function()
		Resolvers.RecordPostageMoneySpent();
	end);
	Resolvers.HookGlobalFunction("ConfirmTalentWipe", function()
		Resolvers.RecordRespecCriteria();
	end);
	if StartAuction then
		Resolvers.HookGlobalFunction("StartAuction", function()
			Resolvers.RecordAuctionPosted();
		end);
	else
		Resolvers.HookTableFunction(C_AuctionHouse, "PostItem", function()
			Resolvers.RecordAuctionPosted();
		end);
		Resolvers.HookTableFunction(C_AuctionHouse, "PostCommodity", function()
			Resolvers.RecordAuctionPosted();
		end);
	end
	if not Resolvers.HookGlobalFunction("PlaceAuctionBid", function(_, _, bidAmount)
		Resolvers.RecordAuctionBid(bidAmount);
	end) then
		Resolvers.HookTableFunction(C_AuctionHouse, "PlaceBid", function(_, bidAmount)
			Resolvers.RecordAuctionBid(bidAmount);
		end);
	end
	Resolvers.HookGlobalFunction("TakeInboxMoney", function(index)
		Resolvers.RecordMailboxAuctionCriteria(index);
	end);
	Resolvers.HookGlobalFunction("TakeInboxItem", function(index)
		Resolvers.RecordMailboxAuctionCriteria(index);
	end);
	Resolvers.HookGlobalFunction("AutoLootMailItem", function(index)
		Resolvers.RecordMailboxAuctionCriteria(index);
	end);
	if not Resolvers.HookGlobalFunction("ConfirmSummon", function()
		Resolvers.RecordSimpleCriteria(CRITERIA_TYPE.ACCEPT_SUMMON, "accept-summon");
	end) then
		Resolvers.HookTableFunction(C_SummonInfo, "ConfirmSummon", function()
			Resolvers.RecordSimpleCriteria(CRITERIA_TYPE.ACCEPT_SUMMON, "accept-summon");
		end);
	end
	if BuyBankSlot then
		Resolvers.HookGlobalFunction("BuyBankSlot", function()
			Resolvers.RecordSimpleCriteria(CRITERIA_TYPE.BANK_SLOTS_PURCHASED, "bank-slot");
		end);
	else
		Resolvers.HookTableFunction(C_Bank, "PurchaseBankTab", function(bankType)
			if bankType == nil or not Enum or not Enum.BankType or bankType == Enum.BankType.Character then
				Resolvers.RecordSimpleCriteria(CRITERIA_TYPE.BANK_SLOTS_PURCHASED, "bank-slot");
			end
		end);
	end
	return true;
end

local criteriaAssetsByType;
local recentCombatCriteria = {};
local genericEmoteCriteriaByName;
local emoteHooksInstalled = false;
local recentEmotes = {};

local INCOMING_SPELL_EVENTS = {
	SPELL_AURA_APPLIED = true,
	SPELL_CAST_SUCCESS = true,
	SPELL_DAMAGE = true,
	SPELL_DRAIN = true,
	SPELL_ENERGIZE = true,
	SPELL_HEAL = true,
	SPELL_INSTAKILL = true,
	SPELL_LEECH = true,
	SPELL_RESURRECT = true,
};

local function GetCriteriaAssetsByType(criteriaType)
	if not criteriaAssetsByType then
		criteriaAssetsByType = {};
		for _, criteria in pairs(CRITERIA_DATA) do
			if Resolvers.IsClientRecordableCriteria(criteria) and not Resolvers.UsesPerCriteriaProgress(criteria) and criteria.asset and criteria.asset ~= 0 then
				criteriaAssetsByType[criteria.type] = criteriaAssetsByType[criteria.type] or {};
				criteriaAssetsByType[criteria.type][criteria.asset] = true;
			end
		end
	end

	return criteriaAssetsByType[criteriaType] or {};
end

-- The player's GUID never changes within a session.
function Resolvers.GetPlayerGUID()
	local playerGUID = Resolvers.playerGUID;
	if not playerGUID then
		playerGUID = UnitGUID("player");
		if Private.IsSecret(playerGUID) then
			return nil;
		end
		Resolvers.playerGUID = playerGUID;
	end
	return playerGUID;
end

function Resolvers.UpdateCachedInstanceMap()
	local _, _, _, _, _, _, _, instanceMapID = GetInstanceInfo();
	Resolvers.cachedInstanceMapID = not Private.IsSecret(instanceMapID) and tonumber(instanceMapID) or nil;
end

local function SourceIsPlayerControlled(sourceGUID, sourceFlags)
	if sourceGUID and sourceGUID == Resolvers.GetPlayerGUID() then
		return true;
	end

	return sourceFlags and HasFlag(sourceFlags, COMBATLOG_OBJECT_AFFILIATION_MINE or 0x00000001);
end

local function SourceIsPlayerGroup(sourceGUID, sourceFlags)
	if SourceIsPlayerControlled(sourceGUID, sourceFlags) then
		return true;
	end

	return sourceFlags
		and (HasFlag(sourceFlags, COMBATLOG_OBJECT_AFFILIATION_PARTY or 0x00000002)
			or HasFlag(sourceFlags, COMBATLOG_OBJECT_AFFILIATION_RAID or 0x00000004));
end

local function DestIsPlayer(destGUID, destFlags)
	if destGUID and destGUID == Resolvers.GetPlayerGUID() then
		return true;
	end

	return destFlags and HasFlag(destFlags, COMBATLOG_OBJECT_AFFILIATION_MINE or 0x00000001) and HasFlag(destFlags, COMBATLOG_OBJECT_TYPE_PLAYER or 0x00000400);
end

GetCreatureIDFromGUID = function(guid)
	if Private.IsSecret(guid) or type(guid) ~= "string" then
		return nil;
	end

	local unitType, _, _, _, _, creatureID = strsplit("-", guid);
	if unitType == "Creature" or unitType == "Vehicle" then
		return tonumber(creatureID);
	end

	return nil;
end

-- Try to find a unit token whose UnitGUID matches `targetGUID`. Used to enrich
-- combat-log driven contexts with a live unit reference for things like
-- UnitIsMounted, UnitSex, UnitCreatureType, and aura scans. Returns nil when no
-- live token currently references the GUID.
Resolvers.englishCreatureTypeNameToID = Resolvers.englishCreatureTypeNameToID or {
	Beast = 1, Dragonkin = 2, Demon = 3, Elemental = 4, Giant = 5,
	Undead = 6, Humanoid = 7, Critter = 8, Mechanical = 9,
	["Not specified"] = 10, Totem = 11, ["Non-combat Pet"] = 12, ["Gas Cloud"] = 13,
};

Resolvers.creatureTypeGlobalNames = Resolvers.creatureTypeGlobalNames or {
	[1] = "CREATURE_TYPE_BEAST",
	[2] = "CREATURE_TYPE_DRAGONKIN",
	[3] = "CREATURE_TYPE_DEMON",
	[4] = "CREATURE_TYPE_ELEMENTAL",
	[5] = "CREATURE_TYPE_GIANT",
	[6] = "CREATURE_TYPE_UNDEAD",
	[7] = "CREATURE_TYPE_HUMANOID",
	[8] = "CREATURE_TYPE_CRITTER",
	[9] = "CREATURE_TYPE_MECHANICAL",
	[10] = "CREATURE_TYPE_NOT_SPECIFIED",
	[11] = "CREATURE_TYPE_TOTEM",
	[12] = "CREATURE_TYPE_NON_COMBAT_PET",
	[13] = "CREATURE_TYPE_GAS_CLOUD",
};

function Resolvers.GetCreatureTypeNameToID()
	if Resolvers.creatureTypeNameToID then
		return Resolvers.creatureTypeNameToID;
	end
	local lookup = {};
	for creatureTypeID, globalName in pairs(Resolvers.creatureTypeGlobalNames or {}) do
		local localizedName = rawget and rawget(_G, globalName) or nil;
		if type(localizedName) == "string" and localizedName ~= "" then
			lookup[localizedName] = creatureTypeID;
			lookup[Resolvers.LocaleLower(localizedName)] = creatureTypeID;
		end
	end
	if Resolvers.IsEnglishClientLocale() then
		for name, creatureTypeID in pairs(Resolvers.englishCreatureTypeNameToID or {}) do
			lookup[name] = creatureTypeID;
			lookup[Resolvers.LocaleLower(name)] = creatureTypeID;
		end
	end
	Resolvers.creatureTypeNameToID = lookup;
	return lookup;
end

function Resolvers.GetCreatureTypeIDFromName(name)
	if type(name) ~= "string" or name == "" then
		return nil;
	end
	local lookup = Resolvers.GetCreatureTypeNameToID();
	return lookup[name] or lookup[Resolvers.LocaleLower(name)];
end

function Resolvers.GetUnitCreatureType(unit)
	local name, id = UnitCreatureType(unit);
	if Private.IsSecret(name) then name = nil; end
	if Private.IsSecret(id) or type(id) ~= "number" or id <= 0 then
		id = name and Resolvers.GetCreatureTypeIDFromName(name) or nil;
	end
	return name, id;
end

local GetTargetRaceID;

local UNIT_TOKEN_CANDIDATES = {
	"target", "mouseover", "softenemy", "softfriend", "focus", "pet", "pettarget",
	"boss1", "boss2", "boss3", "boss4", "boss5",
};

function Resolvers.GetTargetFactCache()
	Private.state = Private.state or {};
	Private.state.targetFacts = Private.state.targetFacts or {};
	return Private.state.targetFacts;
end

-- Past 500 entries, drop facts older than the 60 s that GetCachedTargetFacts still accepts.
function Resolvers.NoteTargetFactAdded(cache)
	local count = (Resolvers.targetFactCount or 0) + 1;
	if count > 500 then
		local now = Resolvers.GetNow();
		count = 1;
		for guid, facts in pairs(cache) do
			if facts.at and (now - facts.at) > 60 then
				cache[guid] = nil;
			else
				count = count + 1;
			end
		end
	end
	Resolvers.targetFactCount = count;
end

function Resolvers.CacheTargetFacts(guid, unit, flags, creatureID)
	if Private.IsSecret(guid) or not guid or guid == "" then
		return nil;
	end
	local cache = Resolvers.GetTargetFactCache();
	local facts = cache[guid];
	if not facts then
		Resolvers.NoteTargetFactAdded(cache);
		facts = {};
	end
	facts.at = Resolvers.GetNow();
	facts.guid = guid;
	facts.flags = flags or facts.flags;
	facts.creatureID = creatureID or facts.creatureID;
	if flags and COMBATLOG_OBJECT_TYPE_PLAYER and HasFlag(flags, COMBATLOG_OBJECT_TYPE_PLAYER) then
		facts.isPlayer = true;
	end
	if flags and COMBATLOG_OBJECT_REACTION_HOSTILE then
		facts.isEnemy = HasFlag(flags, COMBATLOG_OBJECT_REACTION_HOSTILE);
	end

	local unitGUID = unit and UnitExists(unit) and UnitGUID(unit);
	if not Private.IsSecret(unitGUID) and unitGUID == guid then
		facts.unit = unit;
		facts.isPlayer = UnitIsPlayer(unit) == true;
		facts.raceID = GetTargetRaceID(unit) or facts.raceID;
		facts.classID = Resolvers.GetTargetClassID(unit) or facts.classID;
		local sex = UnitSex(unit);
		if not Private.IsSecret(sex) then
			facts.sex = sex or facts.sex;
		end
		local level = UnitLevel(unit);
		if not Private.IsSecret(level) and level and level > 0 then
			facts.level = level;
		end
		if creatureID and not facts.isPlayer and UnitIsTrivial then
			-- A level-up can change a living target's color, even during a pull.
			local dead = facts.isTrivial ~= nil and UnitIsDead(unit);
			if not Private.IsSecret(dead) and dead == false then
				local trivial = UnitIsTrivial(unit);
				if not Private.IsSecret(trivial) and type(trivial) == "boolean" then
					facts.isTrivial = trivial;
				end
			end
		end
		if API.UnitIsMounted then
			facts.isMounted = API.UnitIsMounted(unit) == true;
		end
		local creatureTypeName, creatureTypeID = Resolvers.GetUnitCreatureType(unit);
		facts.creatureTypeName = creatureTypeName or facts.creatureTypeName;
		facts.creatureTypeID = creatureTypeID or facts.creatureTypeID;
	end

	local creature = facts.creatureID and Resolvers.creatures and Resolvers.creatures[facts.creatureID] or nil;
	if creature then
		facts.creatureTypeID = creature.type or facts.creatureTypeID;
		facts.creatureClassification = creature.classification or facts.creatureClassification;
	end
	cache[guid] = facts;
	return facts;
end

function Resolvers.GetCachedTargetFacts(guid)
	if Private.IsSecret(guid) or not guid or guid == "" then
		return nil;
	end
	local facts = Resolvers.GetTargetFactCache()[guid];
	if not facts then
		return nil;
	end
	if facts.at and (Resolvers.GetNow() - facts.at) > 60 then
		Resolvers.GetTargetFactCache()[guid] = nil;
		return nil;
	end
	return facts;
end

local function ResolveUnitTokenForGUID(targetGUID)
	if Private.IsSecret(targetGUID) or not targetGUID or targetGUID == "" then
		return nil;
	end
	if targetGUID == Resolvers.GetPlayerGUID() then
		return "player";
	end
	local function matches(token)
		if not UnitExists(token) then
			return false;
		end
		local tokenGUID = UnitGUID(token);
		return not Private.IsSecret(tokenGUID) and tokenGUID == targetGUID;
	end
	for _, token in ipairs(UNIT_TOKEN_CANDIDATES) do
		if matches(token) then
			return token;
		end
	end
	-- Nameplates: only present on Classic when the unit has a visible plate.
	for i = 1, 40 do
		local token = "nameplate" .. i;
		if matches(token) then
			return token;
		end
	end
	-- Group target tokens (raid/party).
	if IsInRaid() then
		local n = GetNumGroupMembers();
		for i = 1, n do
			local token = "raid" .. i .. "target";
			if matches(token) then
				return token;
			end
		end
	elseif IsInGroup() then
		local n = GetNumGroupMembers();
		for i = 1, n do
			local token = "party" .. i .. "target";
			if matches(token) then
				return token;
			end
		end
	end
	return nil;
end

local function RecordCombatCriteriaAsset(criteriaType, assetID, amount, dedupeWindow)
	assetID = tonumber(assetID);
	if not assetID or assetID == 0 or not GetCriteriaAssetsByType(criteriaType)[assetID] then
		return false;
	end

	if dedupeWindow then
		local now = GetTime();
		local dedupeKey = criteriaType .. ":" .. assetID;
		if recentCombatCriteria[dedupeKey] and now - recentCombatCriteria[dedupeKey] < dedupeWindow then
			return false;
		end
		recentCombatCriteria[dedupeKey] = now;
	end

	Resolvers.IncrementCriteriaAssetProgress(criteriaType, assetID, amount or 1, nil, GetProgressCharacterName());
	return true;
end

-- ============================================================================
-- Modifier tree evaluator
-- ============================================================================
-- Modifier trees gate criteria progress on contextual conditions (target race,
-- map, source zone, item quality, etc.). Each node has an op (2=SingleTrue,
-- 3=SingleFalse, 4=All/AND, 8=Any/OR) and either children (composite) or a
-- type/asset/sec/ter triple (leaf condition).
-- See: https://wow.tools/dbc/?dbc=ModifierTree

local RACE_FILE_TO_ID = {
	Human = 1, Orc = 2, Dwarf = 3, NightElf = 4, Scourge = 5, Undead = 5,
	Tauren = 6, Gnome = 7, Troll = 8, Goblin = 9, BloodElf = 10, Draenei = 11,
};

Resolvers.classFileToID = Resolvers.classFileToID or {
	WARRIOR = 1,
	PALADIN = 2,
	HUNTER = 3,
	ROGUE = 4,
	PRIEST = 5,
	DEATHKNIGHT = 6,
	SHAMAN = 7,
	MAGE = 8,
	WARLOCK = 9,
	MONK = 10,
	DRUID = 11,
};

GetPlayerRaceID = function()
	local _, raceFile = UnitRace("player");
	return raceFile and RACE_FILE_TO_ID[raceFile] or nil;
end

GetTargetRaceID = function(unit)
	if not unit or not UnitExists(unit) or not UnitIsPlayer(unit) then
		return nil;
	end
	local _, raceFile = UnitRace(unit);
	if Private.IsSecret(raceFile) then
		return nil;
	end
	return raceFile and RACE_FILE_TO_ID[raceFile] or nil;
end

function Resolvers.GetTargetClassID(unit)
	if not unit or not UnitExists(unit) or not UnitIsPlayer(unit) then
		return nil;
	end
	local _, classFile = UnitClass(unit);
	if Private.IsSecret(classFile) then
		return nil;
	end
	return classFile and Resolvers.classFileToID[classFile] or nil;
end

function Resolvers.GetRaceAndClassIDFromGUID(guid)
	if Private.IsSecret(guid) or type(guid) ~= "string" or string.sub(guid, 1, 7) ~= "Player-" then
		return nil;
	end
	local _, classFile, _, raceFile = GetPlayerInfoByGUID(guid);
	if Private.IsSecret(classFile) or Private.IsSecret(raceFile) then
		return nil;
	end
	return raceFile and RACE_FILE_TO_ID[raceFile] or nil, classFile and Resolvers.classFileToID[classFile] or nil;
end

GetCurrentMapID = function()
	local _, _, _, _, _, _, _, instanceMapID = GetInstanceInfo();
	instanceMapID = not Private.IsSecret(instanceMapID) and tonumber(instanceMapID) or nil;
	if instanceMapID and instanceMapID > 0 then
		return instanceMapID;
	end
	return GetCurrentZoneAreaID();
end

GetCurrentZoneAreaID = function()
	local uiMapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player");
	uiMapID = not Private.IsSecret(uiMapID) and tonumber(uiMapID) or nil;
	return uiMapID and uiMapID > 0 and uiMapID or nil;
end

function Resolvers.GetAreaZoneID(areaID)
	local areas = data.areas or {};
	for _ = 1, 8 do
		local area = areas[areaID];
		if not area then
			return nil;
		end
		if (tonumber(area.parent) or 0) == 0 then
			return areaID;
		end
		areaID = tonumber(area.parent);
	end
	return nil;
end

function Resolvers.GetAreaName(areaID)
	local name = C_Map.GetAreaInfo(areaID);
	if Private.IsSecret(name) or type(name) ~= "string" or name == "" then
		return nil;
	end
	return name;
end

-- Names repeat inside a zone (Ruins of Ahn'Qiraj) or a map (Forever's City of Dalaran); such a name cannot tell the areas apart.
function Resolvers.IsAreaNameUnique(areaID, areaName)
	Resolvers.uniqueAreaNames = Resolvers.uniqueAreaNames or {};
	local unique = Resolvers.uniqueAreaNames[areaID];
	if unique == nil then
		local areas = data.areas or {};
		local zoneID = Resolvers.GetAreaZoneID(areaID);
		unique = true;
		for otherID, other in pairs(areas) do
			local otherZoneID = Resolvers.GetAreaZoneID(otherID);
			local sameScope;
			if zoneID == areaID then
				sameScope = otherZoneID == otherID and other.continent == areas[areaID].continent;
			else
				sameScope = otherZoneID == zoneID;
			end
			if otherID ~= areaID and sameScope and Resolvers.GetAreaName(otherID) == areaName then
				unique = false;
				break;
			end
		end
		Resolvers.uniqueAreaNames[areaID] = unique;
	end
	return unique;
end

-- nil when unreadable; zone names repeat on other maps (Forever's second Stormwind City), so the map must match too.
function Resolvers.PlayerIsInArea(areaID, allowSubzone)
	local zoneID = Resolvers.GetAreaZoneID(areaID);
	local continentID = zoneID and tonumber(data.areas[areaID].continent);
	if not continentID or (zoneID ~= areaID and not allowSubzone) then
		return nil;
	end
	local _, _, _, _, _, _, _, instanceID = GetInstanceInfo();
	if Private.IsSecret(instanceID) or tonumber(instanceID) == nil then
		return nil;
	end
	if tonumber(instanceID) ~= continentID then
		return false;
	end
	local zoneName, expectedZoneName = GetRealZoneText(), Resolvers.GetAreaName(zoneID);
	if Private.IsSecret(zoneName) or type(zoneName) ~= "string" or zoneName == "" or not expectedZoneName or not Resolvers.IsAreaNameUnique(zoneID, expectedZoneName) then
		return nil;
	end
	if zoneName ~= expectedZoneName then
		return false;
	end
	if zoneID == areaID then
		return true;
	end
	local subZoneName, areaName = GetSubZoneText(), Resolvers.GetAreaName(areaID);
	if Private.IsSecret(subZoneName) or not areaName or not Resolvers.IsAreaNameUnique(areaID, areaName) then
		return nil;
	end
	return subZoneName == areaName;
end

function Resolvers.GetSourceClassID(ctx)
	if type(ctx) == "table" and ctx.sourceClassID then
		return ctx.sourceClassID;
	end
	local _, classFile = UnitClass("player");
	return classFile and Resolvers.classFileToID[classFile] or nil;
end

function Resolvers.GetCurrentInstanceDifficulty(ctx)
	if type(ctx) == "table" then
		local difficultyID = tonumber(ctx.difficultyID or ctx.mapDifficultyID);
		local maxPlayers = tonumber(ctx.maxPlayers or ctx.instanceMaxPlayers);
		if difficultyID or maxPlayers then
			return difficultyID, maxPlayers;
		end
	end
	local _, _, difficultyID, _, maxPlayers = GetInstanceInfo();
	return not Private.IsSecret(difficultyID) and tonumber(difficultyID) or nil,
		not Private.IsSecret(maxPlayers) and tonumber(maxPlayers) or nil;
end

function Resolvers.GetCurrentGroupSize()
	local count = tonumber(GetNumGroupMembers()) or 0;
	if count > 0 then
		return count;
	end
	if IsInRaid() then
		return API.GetNumRaidMembers and (tonumber(API.GetNumRaidMembers()) or 0) or 40;
	end
	if IsInGroup() then
		return API.GetNumPartyMembers and ((tonumber(API.GetNumPartyMembers()) or 0) + 1) or 2;
	end
	return 1;
end

-- Leaf decoders. Each receives (ctx, asset, sec, ter, amount, treeID) and
-- returns boolean. Returning nil from an unknown decoder is treated as false
-- by EvaluateModifierTreeNode.
local MODIFIER_LEAF_DECODERS = {};
local MODIFIER_UNSUPPORTED = {};
Resolvers.modifierUnsupportedTypeLabels = Resolvers.modifierUnsupportedTypeLabels or {};
Resolvers.modifierUnsupportedTypeLabels[2] = "SOURCE_PLAYER_CONDITION";
Resolvers.modifierUnsupportedTypeLabels[18] = "TARGET_AREA_OR_ZONE";
Resolvers.modifierUnsupportedTypeLabels[67] = "WORLD_STATE_EXPRESSION";
Resolvers.modifierUnsupportedTypeLabels[289] = "TIME_EVENT_PASSED";
Resolvers.modifierAlwaysUnsupportedTypes = Resolvers.modifierAlwaysUnsupportedTypes or {};
Resolvers.modifierAlwaysUnsupportedTypes[18] = true;
Resolvers.modifierAlwaysUnsupportedTypes[289] = nil;
Resolvers.modifierPartiallyUnsupportedTypes = Resolvers.modifierPartiallyUnsupportedTypes or {};
Resolvers.modifierPartiallyUnsupportedTypes[2] = true;
Resolvers.modifierPartiallyUnsupportedTypes[67] = true;
Resolvers.modifierPartiallyUnsupportedTypes[289] = true;

Resolvers.worldStateExpressionLabels = Resolvers.worldStateExpressionLabels or {
	[1041] = "Alterac Valley Irondeep Mine Alliance-owned (state 801 == 1)",
	[1043] = "Alterac Valley Irondeep Mine Horde-owned (state 801 == 2)",
	[1057] = "Alterac Valley Coldtooth Mine Horde-owned (state 804 == 2)",
	[1058] = "Alterac Valley Coldtooth Mine Alliance-owned (state 804 == 1)",
	[1368] = "Feast of Winter Veil active",
	[1621] = "Alterac Valley tower A1 Alliance-owned",
	[1622] = "Alterac Valley tower A1 Horde-owned",
	[1625] = "Alterac Valley tower A2 Alliance-owned",
	[1626] = "Alterac Valley tower A2 Horde-owned",
	[1629] = "Alterac Valley tower A3 Alliance-owned",
	[1630] = "Alterac Valley tower A4 Alliance-owned",
	[1631] = "Alterac Valley tower A3 Horde-owned",
	[1632] = "Alterac Valley tower A4 Horde-owned",
	[1633] = "Alterac Valley tower H1 Alliance-owned",
	[1634] = "Alterac Valley tower H2 Alliance-owned",
	[1635] = "Alterac Valley tower H3 Alliance-owned",
	[1636] = "Alterac Valley tower H4 Alliance-owned",
	[1637] = "Alterac Valley tower H1 Horde-owned",
	[1638] = "Alterac Valley tower H2 Horde-owned",
	[1639] = "Alterac Valley tower H3 Horde-owned",
	[1640] = "Alterac Valley tower H4 Horde-owned",
	[2174] = "Children's Week active",
	[2303] = "Warsong Gulch Alliance flag at base while Horde flag carrier is in Silverwing flag room",
	[2304] = "Warsong Gulch Horde flag at base while Alliance flag carrier is in Warsong flag room",
	[4546] = "Brewfest active",
	[5715] = "Arathi Basin final score 1600-1590",
	[5716] = "Arathi Basin shutout",
	[5717] = "Arathi Basin all five bases controlled",
	[5718] = "Warsong Gulch shutout",
	[5719] = "Eye of the Storm four bases controlled",
	[5720] = "Eye of the Storm shutout",
	[5723] = "Alterac Valley Alliance captains survived",
	[5724] = "Alterac Valley Horde captains survived",
	[5809] = "Arathi Basin Alliance overcame 500-resource deficit",
	[5810] = "Arathi Basin Horde overcame 500-resource deficit",
};

function Resolvers.GetWorldStateExpressionLabel(asset)
	asset = tonumber(asset) or 0;
	return Resolvers.worldStateExpressionLabels and Resolvers.worldStateExpressionLabels[asset] or nil;
end

function Resolvers.IsKnownWorldStateExpressionAsset(asset)
	return Resolvers.GetWorldStateExpressionLabel and Resolvers.GetWorldStateExpressionLabel(asset) ~= nil;
end

function Resolvers.DebugUnsupportedModifier(ctx, nodeType, asset, treeID)
	local label = (Resolvers.modifierUnsupportedTypeLabels and Resolvers.modifierUnsupportedTypeLabels[nodeType]) or ("type " .. tostring(nodeType));
	local assetLabel = nodeType == 67 and Resolvers.GetWorldStateExpressionLabel and Resolvers.GetWorldStateExpressionLabel(asset) or nil;
	DebugDataInvariant("unsupported-modifier-leaf:" .. tostring(nodeType) .. ":" .. tostring(treeID or asset), "unsupported " .. label .. " modifier type " .. tostring(nodeType) .. " asset " .. tostring(asset or 0) .. (assetLabel and (" (" .. assetLabel .. ")") or "") .. " in tree " .. tostring(treeID or "?") .. FormatDebugContext(ctx));
	return MODIFIER_UNSUPPORTED;
end

function Resolvers.GetCurrentCalendarDate(ctx)
	if type(ctx) == "table" and ctx.month and (ctx.monthDay or ctx.day) then
		return tonumber(ctx.year), tonumber(ctx.month), tonumber(ctx.monthDay or ctx.day);
	end
	local ok, calendarTime = pcall(C_DateAndTime.GetCurrentCalendarTime);
	if ok and type(calendarTime) == "table" then
		local year = tonumber(calendarTime.year);
		local month = tonumber(calendarTime.month);
		local day = tonumber(calendarTime.monthDay or calendarTime.day);
		if year and month and day then
			return year, month, day;
		end
	end
	if CalendarGetDate then
		local ok, _, month, day, year = pcall(CalendarGetDate);
		if ok and month and day then
			return tonumber(year), tonumber(month), tonumber(day);
		end
	end
	local now = type(ctx) == "table" and tonumber(ctx.now) or nil;
	ok, calendarTime = pcall(date, "*t", now);
	if ok and type(calendarTime) == "table" then
		return tonumber(calendarTime.year), tonumber(calendarTime.month), tonumber(calendarTime.day);
	end
	ok, calendarTime = pcall(date, "*t");
	if ok and type(calendarTime) == "table" then
		return tonumber(calendarTime.year), tonumber(calendarTime.month), tonumber(calendarTime.day);
	end
	return nil, nil, nil;
end

Resolvers.holidayNamePatterns = Resolvers.holidayNamePatterns or {
	winterVeil = { "winter veil", "winterveil" },
	childrensWeek = { "children's week", "childrens week", "children" },
	brewfest = { "brewfest" },
};

Resolvers.holidayStableTextPatterns = Resolvers.holidayStableTextPatterns or {
	winterVeil = { "winterveil", "winter_veil", "winter-veil" },
	childrensWeek = { "childrensweek", "childrens_week", "childrenweek" },
	brewfest = { "brewfest" },
};

Resolvers.holidayDateRanges = Resolvers.holidayDateRanges or {
	winterVeil = { { 12, 15, 12, 31 }, { 1, 1, 1, 2 } },
	childrensWeek = { { 5, 1, 5, 7 } },
	brewfest = { { 9, 20, 10, 6 } },
};

function Resolvers.CalendarTextMatchesHolidayKey(text, holidayKey)
	if not Resolvers.IsEnglishClientLocale() then
		return false;
	end
	if type(text) ~= "string" then
		return false;
	end
	local lowerText = Resolvers.LocaleLower(text);
	local patterns = Resolvers.holidayNamePatterns and Resolvers.holidayNamePatterns[holidayKey];
	if not patterns then
		return false;
	end
	for _, pattern in ipairs(patterns) do
		if string.find(lowerText, pattern, 1, true) then
			return true;
		end
	end
	return false;
end

function Resolvers.CalendarStableTextMatchesHolidayKey(text, holidayKey)
	if type(text) ~= "string" then
		return false;
	end
	local lowerText = Resolvers.LocaleLower(text);
	local patterns = Resolvers.holidayStableTextPatterns and Resolvers.holidayStableTextPatterns[holidayKey];
	if not patterns then
		return false;
	end
	for _, pattern in ipairs(patterns) do
		if string.find(lowerText, pattern, 1, true) then
			return true;
		end
	end
	return false;
end

function Resolvers.CalendarRecordHasStableHolidayToken(record, holidayKey)
	if type(record) ~= "table" then
		return false;
	end
	for key, value in pairs(record) do
		if type(value) == "string" and Resolvers.CalendarStableTextMatchesHolidayKey(value, holidayKey) then
			local lowerKey = Resolvers.LocaleLower(key);
			if string.find(lowerKey, "texture", 1, true) or string.find(lowerKey, "icon", 1, true) or string.find(lowerKey, "atlas", 1, true) or string.find(lowerKey, "file", 1, true) then
				return true;
			end
		end
	end
	return false;
end

function Resolvers.DateMatchesHolidayRange(month, day, range)
	if type(range) ~= "table" then
		return false;
	end
	local startMonth, startDay, endMonth, endDay = range[1], range[2], range[3], range[4];
	if not startMonth or not startDay or not endMonth or not endDay then
		return false;
	end
	if startMonth <= endMonth then
		return (month > startMonth or (month == startMonth and day >= startDay)) and (month < endMonth or (month == endMonth and day <= endDay));
	end
	return (month > startMonth or (month == startMonth and day >= startDay)) or (month < endMonth or (month == endMonth and day <= endDay));
end

function Resolvers.DateLikelyMatchesHolidayKey(month, day, holidayKey)
	month = tonumber(month);
	day = tonumber(day);
	if not month or not day then
		return false;
	end
	local ranges = Resolvers.holidayDateRanges and Resolvers.holidayDateRanges[holidayKey];
	if type(ranges) ~= "table" then
		return false;
	end
	for _, range in ipairs(ranges) do
		if Resolvers.DateMatchesHolidayRange(month, day, range) then
			return true;
		end
	end
	return false;
end

function Resolvers.CalendarEventMatchesHolidayKey(event, holidayInfo, holidayKey)
	if type(event) ~= "table" then
		return false;
	end
	local calendarType = event.calendarType;
	if calendarType and calendarType ~= "HOLIDAY" and calendarType ~= "HOLIDAY_WEEKLY" and calendarType ~= "HOLIDAY_DARKMOON" and calendarType ~= "HOLIDAY_BATTLEGROUND" then
		return false;
	end
	if Resolvers.CalendarRecordHasStableHolidayToken(event, holidayKey) or Resolvers.CalendarRecordHasStableHolidayToken(holidayInfo, holidayKey) then
		return true;
	end
	if Resolvers.CalendarTextMatchesHolidayKey(event.title, holidayKey) then
		return true;
	end
	if type(holidayInfo) == "table" and (Resolvers.CalendarTextMatchesHolidayKey(holidayInfo.name, holidayKey) or Resolvers.CalendarTextMatchesHolidayKey(holidayInfo.description, holidayKey)) then
		return true;
	end
	return false;
end

function Resolvers.IsCalendarHolidayActive(ctx, holidayKey)
	local calendar = rawget and rawget(_G, "C_Calendar") or nil;
	if type(calendar) ~= "table" or type(calendar.GetNumDayEvents) ~= "function" or type(calendar.GetDayEvent) ~= "function" then
		return nil;
	end
	local _, month, day = Resolvers.GetCurrentCalendarDate(ctx);
	if not month or not day then
		return nil;
	end
	if type(calendar.OpenCalendar) == "function" and not (Private.state and Private.state.calendarOpenedForHolidayScan) then
		Private.state = Private.state or {};
		Private.state.calendarOpenedForHolidayScan = true;
		pcall(calendar.OpenCalendar);
	end
	if type(calendar.SetAbsMonth) == "function" then
		local year = select(1, Resolvers.GetCurrentCalendarDate(ctx));
		if year then
			pcall(calendar.SetAbsMonth, month, year);
		end
	end
	local ok, numEvents = pcall(calendar.GetNumDayEvents, 0, day);
	if not ok or type(numEvents) ~= "number" then
		return nil;
	end
	local sawHolidayOnLikelyDate = false;
	for eventIndex = 1, numEvents do
		local eventOK, event = pcall(calendar.GetDayEvent, 0, day, eventIndex);
		if eventOK and type(event) == "table" then
			local calendarType = event.calendarType;
			if Resolvers.DateLikelyMatchesHolidayKey(month, day, holidayKey) and (not calendarType or calendarType == "HOLIDAY" or calendarType == "HOLIDAY_WEEKLY" or calendarType == "HOLIDAY_DARKMOON" or calendarType == "HOLIDAY_BATTLEGROUND") then
				sawHolidayOnLikelyDate = true;
			end
			local holidayInfo;
			if type(calendar.GetHolidayInfo) == "function" then
				local holidayOK, info = pcall(calendar.GetHolidayInfo, 0, day, eventIndex);
				if holidayOK then
					holidayInfo = info;
				end
			end
			if Resolvers.CalendarEventMatchesHolidayKey(event, holidayInfo, holidayKey) then
				return true;
			end
		end
	end
	if sawHolidayOnLikelyDate then
		return true;
	end
	return false;
end

function Resolvers.IsKnownHolidayActive(ctx, holidayKey)
	if type(ctx) == "table" and type(ctx.holidayActive) == "table" and ctx.holidayActive[holidayKey] ~= nil then
		return ctx.holidayActive[holidayKey] == true;
	end
	local calendarResult = Resolvers.IsCalendarHolidayActive(ctx, holidayKey);
	if calendarResult ~= nil then
		return calendarResult;
	end
	return nil;
end

function Resolvers.GetWorldStateValue(ctx, worldStateID)
	worldStateID = tonumber(worldStateID) or 0;
	if worldStateID == 0 then
		return nil;
	end
	if type(ctx) == "table" then
		local values = ctx.worldStates or ctx.worldStateValues;
		if type(values) == "table" and values[worldStateID] ~= nil then
			return tonumber(values[worldStateID]);
		end
	end
	local getter = rawget and rawget(_G, "GetWorldState") or nil;
	if type(getter) == "function" then
		local ok, value = pcall(getter, worldStateID);
		if ok and value ~= nil then
			return tonumber(value);
		end
	end
	local worldStateInfo = rawget and rawget(_G, "C_WorldStateInfo") or nil;
	if type(worldStateInfo) == "table" and type(worldStateInfo.GetState) == "function" then
		local ok, value = pcall(worldStateInfo.GetState, worldStateID);
		if ok and value ~= nil then
			return tonumber(value);
		end
	end
	local mapValues = Resolvers.GetWorldStateMapCache(ctx, "worldStateValuesByMap");
	if type(mapValues) == "table" and mapValues[worldStateID] ~= nil then
		return tonumber(mapValues[worldStateID]);
	end
	if Private.state and type(Private.state.worldStateValues) == "table" and Private.state.worldStateValues[worldStateID] ~= nil then
		return tonumber(Private.state.worldStateValues[worldStateID]);
	end
	return nil;
end

function Resolvers.CompareWorldStateValue(ctx, worldStateID, operator, expected)
	local value = Resolvers.GetWorldStateValue(ctx, worldStateID);
	if value == nil then
		return nil;
	end
	expected = tonumber(expected) or 0;
	if operator == "eq" then
		return value == expected;
	elseif operator == "gt" then
		return value > expected;
	elseif operator == "ge" then
		return value >= expected;
	end
	return nil;
end

function Resolvers.ExprAnd(left, right)
	if left == false or right == false then
		return false;
	end
	if left == true and right == true then
		return true;
	end
	return nil;
end

function Resolvers.ExprOr(left, right)
	if left == true or right == true then
		return true;
	end
	if left == false and right == false then
		return false;
	end
	return nil;
end

function Resolvers.EitherWorldStateEquals(ctx, leftID, rightID, expected)
	local left = Resolvers.GetWorldStateValue(ctx, leftID);
	local right = Resolvers.GetWorldStateValue(ctx, rightID);
	if left == nil or right == nil then
		return nil;
	end
	return left == expected or right == expected;
end

function Resolvers.EvaluateKnownWorldStateExpression(ctx, asset)
	asset = tonumber(asset) or 0;
	if type(ctx) == "table" and type(ctx.worldStateExpressions) == "table" and ctx.worldStateExpressions[asset] ~= nil then
		return ctx.worldStateExpressions[asset] == true;
	end
	local mapExpressions = Resolvers.GetWorldStateMapCache(ctx, "worldStateExpressionsByMap");
	if type(mapExpressions) == "table" and mapExpressions[asset] == true then
		return true;
	end

	if asset == 1368 then return Resolvers.IsKnownHolidayActive(ctx, "winterVeil"); end
	if asset == 2174 then return Resolvers.IsKnownHolidayActive(ctx, "childrensWeek"); end
	if asset == 4546 then return Resolvers.IsKnownHolidayActive(ctx, "brewfest"); end

	if asset == 1041 then return Resolvers.CompareWorldStateValue(ctx, 801, "eq", 1); end
	if asset == 1043 then return Resolvers.CompareWorldStateValue(ctx, 801, "eq", 2); end
	if asset == 1057 then return Resolvers.CompareWorldStateValue(ctx, 804, "eq", 2); end
	if asset == 1058 then return Resolvers.CompareWorldStateValue(ctx, 804, "eq", 1); end
	if asset == 1621 then return Resolvers.CompareWorldStateValue(ctx, 1181, "eq", 1); end
	if asset == 1622 then return Resolvers.CompareWorldStateValue(ctx, 1181, "eq", 2); end
	if asset == 1625 then return Resolvers.CompareWorldStateValue(ctx, 1182, "eq", 1); end
	if asset == 1626 then return Resolvers.CompareWorldStateValue(ctx, 1182, "eq", 2); end
	if asset == 1629 then return Resolvers.CompareWorldStateValue(ctx, 1183, "eq", 1); end
	if asset == 1630 then return Resolvers.CompareWorldStateValue(ctx, 1184, "eq", 1); end
	if asset == 1631 then return Resolvers.CompareWorldStateValue(ctx, 1183, "eq", 2); end
	if asset == 1632 then return Resolvers.CompareWorldStateValue(ctx, 1184, "eq", 2); end
	if asset == 1633 then return Resolvers.CompareWorldStateValue(ctx, 1185, "eq", 1); end
	if asset == 1634 then return Resolvers.CompareWorldStateValue(ctx, 1186, "eq", 1); end
	if asset == 1635 then return Resolvers.CompareWorldStateValue(ctx, 1187, "eq", 1); end
	if asset == 1636 then return Resolvers.CompareWorldStateValue(ctx, 1188, "eq", 1); end
	if asset == 1637 then return Resolvers.CompareWorldStateValue(ctx, 1185, "eq", 2); end
	if asset == 1638 then return Resolvers.CompareWorldStateValue(ctx, 1186, "eq", 2); end
	if asset == 1639 then return Resolvers.CompareWorldStateValue(ctx, 1187, "eq", 2); end
	if asset == 1640 then return Resolvers.CompareWorldStateValue(ctx, 1188, "eq", 2); end

	if asset == 2303 then
		local result = Resolvers.ExprAnd(Resolvers.CompareWorldStateValue(ctx, 1545, "eq", 1), Resolvers.CompareWorldStateValue(ctx, 1664, "gt", 0));
		return result ~= nil and result or Resolvers.IsWarsongFlagAtBase(ctx, "Alliance");
	elseif asset == 2304 then
		local result = Resolvers.ExprAnd(Resolvers.CompareWorldStateValue(ctx, 1546, "eq", 1), Resolvers.CompareWorldStateValue(ctx, 1664, "gt", 0));
		return result ~= nil and result or Resolvers.IsWarsongFlagAtBase(ctx, "Horde");
	end

	if asset == 5715 then return Resolvers.EitherWorldStateEquals(ctx, 1776, 1777, 1590); end
	if asset == 5716 then return Resolvers.EitherWorldStateEquals(ctx, 1776, 1777, 0); end
	if asset == 5717 then return Resolvers.ExprOr(Resolvers.CompareWorldStateValue(ctx, 1779, "eq", 5), Resolvers.CompareWorldStateValue(ctx, 1778, "eq", 5)); end
	if asset == 5718 then
		local hordeCaptures = Resolvers.GetWorldStateValue(ctx, 1581);
		local allianceCaptures = Resolvers.GetWorldStateValue(ctx, 1582);
		if hordeCaptures == nil or allianceCaptures == nil then return nil; end
		return (hordeCaptures - allianceCaptures == 3) or (allianceCaptures - hordeCaptures == 3);
	end
	if asset == 5719 then return Resolvers.ExprOr(Resolvers.CompareWorldStateValue(ctx, 2752, "eq", 4), Resolvers.CompareWorldStateValue(ctx, 2753, "eq", 4)); end
	if asset == 5720 then return Resolvers.EitherWorldStateEquals(ctx, 2749, 2750, 0); end
	-- Captain survival (1351/1352) is not exposed to addons on any client.
	if asset == 5723 or asset == 5724 then return false; end
	if asset == 5809 then return Resolvers.CompareWorldStateValue(ctx, 3645, "eq", 1); end
	if asset == 5810 then return Resolvers.CompareWorldStateValue(ctx, 3644, "eq", 1); end

	return nil;
end

function Resolvers.GetPlayerFactionName(ctx)
	if type(ctx) == "table" and ctx.sourceFaction then
		return ctx.sourceFaction;
	end
	return UnitFactionGroup("player");
end

function Resolvers.PlayerHasTitle(titleID)
	titleID = tonumber(titleID) or 0;
	if titleID == 0 then return false; end
	local ok, known = pcall(IsTitleKnown, titleID);
	if ok and known then return true; end
	local currentTitle = GetCurrentTitle();
	return tonumber(currentTitle) == titleID;
end

function Resolvers.GetLFGDungeonFinderCategory()
	return tonumber(LE_LFG_CATEGORY_LFD) or 1;
end

function Resolvers.GetLFGDungeonFinderMode()
	local ok, mode = pcall(GetLFGMode, Resolvers.GetLFGDungeonFinderCategory());
	if ok then
		return mode;
	end

	ok, mode = pcall(GetLFGMode);
	return ok and mode or nil;
end

function Resolvers.IsRandomLFGDungeonID(lfgDungeonID)
	lfgDungeonID = tonumber(lfgDungeonID) or 0;
	if lfgDungeonID == 0 then
		return false;
	end

	local ok, _, typeID = pcall(GetLFGDungeonInfo, lfgDungeonID);
	return ok and tonumber(typeID) == 6;
end

function Resolvers.IsQueuedForRandomLFGDungeon()
	local results = { pcall(GetLFGQueueStats, Resolvers.GetLFGDungeonFinderCategory()) };
	if not results[1] or not results[2] then
		return false;
	end

	return Resolvers.IsRandomLFGDungeonID(results[19]);
end

function Resolvers.GetCurrentLFGProposalIsRandom()
	local ok, proposalExists, _, typeID = pcall(GetLFGProposal);
	if not ok or not proposalExists then
		return nil;
	end
	return tonumber(typeID) == 6;
end

function Resolvers.RecordLFGState(event)
	local proposalIsRandom = Resolvers.GetCurrentLFGProposalIsRandom();
	if proposalIsRandom ~= nil then
		Private.lfgLastProposalIsRandom = proposalIsRandom;
		if proposalIsRandom then
			Private.lfgQueuedForRandomDungeon = true;
		end
	elseif event == "LFG_PROPOSAL_FAILED" then
		Private.lfgLastProposalIsRandom = false;
	end

	local queuedForRandom = Resolvers.IsQueuedForRandomLFGDungeon();
	if queuedForRandom then
		Private.lfgQueuedForRandomDungeon = true;
	end

	local mode = Resolvers.GetLFGDungeonFinderMode();
	if mode == "lfgparty" then
		if queuedForRandom or Private.lfgQueuedForRandomDungeon == true or Private.lfgLastProposalIsRandom == true then
			Private.lfgCurrentDungeonIsRandom = true;
		end
	elseif mode == nil then
		Private.lfgCurrentDungeonIsRandom = false;
		Private.lfgQueuedForRandomDungeon = false;
		Private.lfgLastProposalIsRandom = false;
	elseif mode ~= "proposal" and mode ~= "accepted" and mode ~= "queued" and mode ~= "rolecheck" and mode ~= "suspended" then
		Private.lfgCurrentDungeonIsRandom = false;
	end

	return mode == "lfgparty" and Private.lfgCurrentDungeonIsRandom == true;
end

function Resolvers.IsInRandomLFGDungeon(ctx)
	if type(ctx) == "table" and ctx.inRandomLFG ~= nil then
		return ctx.inRandomLFG == true;
	end
	return Resolvers.RecordLFGState() == true;
end

-- 1: SOURCE_DRUNK_VALUE >= asset
MODIFIER_LEAF_DECODERS[1] = function(ctx, asset)
	local drunk = GetInebriateLevel and GetInebriateLevel("player") or 0;
	return (drunk or 0) >= (asset or 0);
end;

-- 2: SOURCE_PLAYER_CONDITION. Only the Classic/TBC-generated source
-- conditions with known client-observable meaning are evaluated here.
MODIFIER_LEAF_DECODERS[2] = function(ctx, asset, _, _, _, treeID)
	asset = tonumber(asset) or 0;
	if asset == 923 then
		return Resolvers.GetPlayerFactionName(ctx) == "Horde";
	elseif asset == 924 then
		return Resolvers.GetPlayerFactionName(ctx) == "Alliance";
	elseif asset == 6686 then
		return Resolvers.PlayerHasTitle(36);
	end
	return Resolvers.DebugUnsupportedModifier(ctx, 2, asset, treeID);
end;

-- 3: ITEM_LEVEL >= asset
MODIFIER_LEAF_DECODERS[3] = function(ctx, asset)
	if not ctx.itemLevel then return false; end
	return ctx.itemLevel >= (asset or 0);
end;

-- 4: TARGET_CREATURE_ENTRY == asset
MODIFIER_LEAF_DECODERS[4] = function(ctx, asset)
	if not ctx.creatureID then return false; end
	return ctx.creatureID == asset;
end;

-- 5: TARGET_MUST_BE_PLAYER
MODIFIER_LEAF_DECODERS[5] = function(ctx)
	if ctx.destFlags and COMBATLOG_OBJECT_TYPE_PLAYER then
		return HasFlag(ctx.destFlags, COMBATLOG_OBJECT_TYPE_PLAYER);
	end
	return ctx.targetIsPlayer == true;
end;

-- 6: TARGET_MUST_BE_DEAD (post-PARTY_KILL is always satisfied)
MODIFIER_LEAF_DECODERS[6] = function(ctx)
	return ctx.targetIsDead ~= false;
end;

-- 7: TARGET_MUST_BE_ENEMY
MODIFIER_LEAF_DECODERS[7] = function(ctx)
	if ctx.destFlags and COMBATLOG_OBJECT_REACTION_HOSTILE then
		return HasFlag(ctx.destFlags, COMBATLOG_OBJECT_REACTION_HOSTILE);
	end
	return ctx.targetIsEnemy ~= false;
end;

-- 8: SOURCE_HAS_AURA spellID=asset on player
MODIFIER_LEAF_DECODERS[8] = function(_, asset)
	if not asset or asset == 0 then return true; end
	if AuraUtil and AuraUtil.FindAuraBySpellID then
		return AuraUtil.FindAuraBySpellID(asset, "player") ~= nil;
	end
	return false;
end;

-- 10: TARGET_HAS_AURA spellID=asset on resolved target unit
MODIFIER_LEAF_DECODERS[10] = function(ctx, asset)
	if not asset or asset == 0 then return true; end
	if not ctx.targetUnit then return false; end
	if AuraUtil and AuraUtil.FindAuraBySpellID then
		return AuraUtil.FindAuraBySpellID(asset, ctx.targetUnit) ~= nil;
	end
	return false;
end;

-- 11: TARGET_HAS_AURA_TYPE asset = SpellAuraType (78 = SPELL_AURA_MOUNTED)
-- Used by ach 223 Sickly Gazelle (mounted enemy player).
MODIFIER_LEAF_DECODERS[11] = function(ctx, asset)
	if asset == 78 then
		if ctx.targetIsMounted ~= nil then
			return ctx.targetIsMounted == true;
		end
		if ctx.targetUnit and API.UnitIsMounted then
			return API.UnitIsMounted(ctx.targetUnit) and true or false;
		end
		return false;
	end
	return false;
end;

-- 14: ITEM_QUALITY_MIN >= asset
MODIFIER_LEAF_DECODERS[14] = function(ctx, asset)
	if not ctx.itemQuality then return false; end
	return ctx.itemQuality >= (asset or 0);
end;

-- 15: ITEM_QUALITY == asset.
MODIFIER_LEAF_DECODERS[15] = function(ctx, asset)
	if not ctx.itemQuality then return false; end
	return ctx.itemQuality == asset;
end;

-- 16: SOURCE_IS_ALIVE.
MODIFIER_LEAF_DECODERS[16] = function(ctx)
	if type(ctx) == "table" and ctx.sourceIsAlive ~= nil then
		return ctx.sourceIsAlive == true;
	end
	return UnitIsDeadOrGhost("player") ~= true;
end;

-- 17: SOURCE_AREA_OR_ZONE: the player's zone or subzone is asset (AreaTable id).
MODIFIER_LEAF_DECODERS[17] = function(_, asset)
	local inArea = Resolvers.PlayerIsInArea(tonumber(asset), true);
	if inArea == nil then
		return MODIFIER_UNSUPPORTED;
	end
	return inArea;
end;

-- 18: TARGET_AREA_OR_ZONE. Addons cannot read where another unit stands.
MODIFIER_LEAF_DECODERS[18] = function(ctx, asset, _, _, _, treeID)
	return Resolvers.DebugUnsupportedModifier(ctx, 18, asset, treeID);
end;

-- 20: MAP_DIFFICULTY_OLD. Normal/heroic for dungeons, 10/25 players for raids.
MODIFIER_LEAF_DECODERS[20] = function(ctx, asset)
	local expected = tonumber(asset) or 0;
	if type(ctx) == "table" and ctx.oldMapDifficulty ~= nil then
		return tonumber(ctx.oldMapDifficulty) == expected;
	end
	local difficultyID, maxPlayers = Resolvers.GetCurrentInstanceDifficulty(ctx);
	if maxPlayers == 5 then
		if not difficultyID or difficultyID <= 0 then return false; end
		if GetDifficultyInfo then
			local _, mode, heroic = GetDifficultyInfo(difficultyID);
			return not Private.IsSecret(mode) and mode == "party" and not Private.IsSecret(heroic)
				and type(heroic) == "boolean" and expected == (heroic and 1 or 0);
		end
		return (expected == 0 and (difficultyID == 1 or difficultyID == 173))
			or (expected == 1 and (difficultyID == 2 or difficultyID == 174));
	end
	if not maxPlayers or maxPlayers == 0 then
		return false;
	end
	if expected == 0 then
		return maxPlayers <= 10;
	elseif expected == 1 then
		return maxPlayers >= 25;
	end
	return false;
end;

-- 21: Prefer the client's level-dependent grey threshold over the fixed data fallback.
MODIFIER_LEAF_DECODERS[21] = function(ctx, asset)
	if ctx.killGrantedXP == true then return true; end
	local facts = ctx.targetFacts;
	if facts and facts.isTrivial ~= nil and not ctx.targetIsPlayer
		and not Private.IsSecret(ctx.destGUID) and facts.guid == ctx.destGUID then
		return not facts.isTrivial;
	end
	local targetLevel = ctx.targetLevel;
	if not Private.IsSecret(targetLevel) and not targetLevel and ctx.targetUnit then
		local guid = UnitGUID(ctx.targetUnit);
		if Private.IsSecret(guid) or not guid or Private.IsSecret(ctx.destGUID) or guid ~= ctx.destGUID then
			return MODIFIER_UNSUPPORTED;
		end
		targetLevel = UnitLevel(ctx.targetUnit);
	end
	local playerLevel = UnitLevel("player");
	if Private.IsSecret(targetLevel) or not targetLevel or targetLevel <= 0
		or Private.IsSecret(playerLevel) or not playerLevel or playerLevel <= 0 then
		return MODIFIER_UNSUPPORTED;
	end
	return playerLevel - targetLevel <= (asset or 0);
end;

-- 24: ARENA_TYPE / PlayerInArenaWithTeamSize. Also applies to skirmishes.
MODIFIER_LEAF_DECODERS[24] = function(ctx, asset)
	if Private.IsSecret(ctx.arenaTeamSize) then return false; end
	if not ctx.arenaTeamSize then ctx = Resolvers.GetActiveArenaContext(); end
	return ctx ~= nil and ctx.arenaTeamSize == asset;
end;

-- 25: SOURCE_RACE == asset (ChrRaces id).
MODIFIER_LEAF_DECODERS[25] = function(ctx, asset)
	local raceID = ctx.sourceRaceID or GetPlayerRaceID();
	return raceID ~= nil and raceID == asset;
end;

-- 26: SOURCE_CLASS == asset.
MODIFIER_LEAF_DECODERS[26] = function(ctx, asset)
	local classID = Resolvers.GetSourceClassID(ctx);
	return classID ~= nil and classID == asset;
end;

-- 27: TARGET_RACE == asset (ChrRaces id).
MODIFIER_LEAF_DECODERS[27] = function(ctx, asset)
	local raceID = ctx.targetRaceID or GetTargetRaceID(ctx.targetUnit) or Resolvers.GetRaceAndClassIDFromGUID(ctx.destGUID);
	return raceID ~= nil and raceID == asset;
end;

-- 28: TARGET_CLASS == asset.
MODIFIER_LEAF_DECODERS[28] = function(ctx, asset)
	local classID = ctx.targetClassID or Resolvers.GetTargetClassID(ctx.targetUnit) or select(2, Resolvers.GetRaceAndClassIDFromGUID(ctx.destGUID));
	return classID ~= nil and classID == asset;
end;

-- 29: MAX_GROUP_MEMBERS. Used by raid-size challenge criteria as a strict
-- "fewer than asset players" check (e.g. asset 9 means 8 or fewer).
MODIFIER_LEAF_DECODERS[29] = function(ctx, asset)
	local groupSize = ctx and tonumber(ctx.groupSize or ctx.groupMembers) or nil;
	if not groupSize then
		groupSize = Resolvers.GetCurrentGroupSize();
	end
	return groupSize < (tonumber(asset) or 0);
end;

-- 30: TARGET_CREATURE_TYPE asset = CreatureType id. Prefer generated creature
-- metadata from the combat-log creature ID; fall back to localized
-- UnitCreatureType only when the unit token is still resolvable.
MODIFIER_LEAF_DECODERS[30] = function(ctx, asset)
	if ctx.creatureTypeID then
		return ctx.creatureTypeID == asset;
	end
	if ctx.creatureID and Resolvers.creatures and Resolvers.creatures[ctx.creatureID] then
		return Resolvers.creatures[ctx.creatureID].type == asset;
	end
	if not ctx.targetUnit or not UnitCreatureType then return false; end
	local guid = UnitGUID(ctx.targetUnit);
	if Private.IsSecret(guid) or not guid or Private.IsSecret(ctx.destGUID) or guid ~= ctx.destGUID then return false; end
	local _, id = Resolvers.GetUnitCreatureType(ctx.targetUnit);
	return id ~= nil and id == asset;
end;

-- 32: SOURCE_MAP == asset (instance map id; a nil asset is the Eastern Kingdoms, 0).
MODIFIER_LEAF_DECODERS[32] = function(_, asset)
	local _, _, _, _, _, _, _, instanceID = GetInstanceInfo();
	if Private.IsSecret(instanceID) or tonumber(instanceID) == nil then
		return false;
	end
	return tonumber(instanceID) == (tonumber(asset) or 0);
end;

-- 34: ITEM_SUBCLASS in the loot-stat row for achievement 1518
-- (Fish caught). Modern enum tables label this numeric slot as battle-pet
-- team level, but the 3.4.5 data uses it to filter fishing loot to subclass 8
-- (Cooking) items.
MODIFIER_LEAF_DECODERS[34] = function(ctx, asset)
	local expectedSubclass = tonumber(asset) or 0;
	if expectedSubclass == 0 then
		return false;
	end

	local itemSubclass = type(ctx) == "table" and tonumber(ctx.itemSubclass or ctx.itemSubClass) or nil;
	if not itemSubclass and type(ctx) == "table" and ctx.itemID then
		local itemRecord = ITEM_DATA[ctx.itemID];
		itemSubclass = itemRecord and tonumber(itemRecord.subclass) or nil;
	end
	return itemSubclass ~= nil and itemSubclass == expectedSubclass;
end;

-- 35: NOT_IN_GROUP.
MODIFIER_LEAF_DECODERS[35] = function(ctx)
	if type(ctx) == "table" and ctx.inGroup ~= nil then
		return ctx.inGroup ~= true;
	end
	return Resolvers.GetCurrentGroupSize() <= 1;
end;

-- 41: SOURCE_ZONE: the player's zone is asset (AreaTable id).
MODIFIER_LEAF_DECODERS[41] = function(_, asset)
	local inZone = Resolvers.PlayerIsInArea(tonumber(asset), false);
	if inZone == nil then
		return MODIFIER_UNSUPPORTED;
	end
	return inZone;
end;

-- 46: TARGET_HEALTH_PCT_LOWER. At PARTY_KILL the target HP is 0 so
-- threshold checks (asset 5 -> health <= 5%) are trivially satisfied. For
-- contexts that pre-fill ctx.targetHealthPct (e.g. spell-cast events) we
-- compare against the live percentage.
MODIFIER_LEAF_DECODERS[46] = function(ctx, asset)
	if ctx.targetHealthPct ~= nil then
		return ctx.targetHealthPct <= (asset or 0);
	end
	return true;
end;

-- 55: TARGET_PLAYER_CONDITION asset = PlayerCondition.dbc id. We support the
-- conditions actually referenced by gated achievements:
--   8128 = "is female player" (ach 2422 Shake Your Bunny-Maker, Spring
--          Flowers transforms only female targets).
MODIFIER_LEAF_DECODERS[55] = function(ctx, asset)
	if asset == 8128 then
		if ctx.targetSex then
			return ctx.targetIsPlayer == true and ctx.targetSex == 3;
		end
		if not ctx.targetUnit or not UnitIsPlayer(ctx.targetUnit) then
			return false;
		end
		local sex = UnitSex(ctx.targetUnit);
		return not Private.IsSecret(sex) and sex == 3;
	end
	return false;
end;

-- 56: PLAYER_ACHIEVEMENT_POINTS >= asset.
MODIFIER_LEAF_DECODERS[56] = function(_, asset)
	if not Achievements.GetTotalAchievementPoints then return false; end
	return (Achievements.GetTotalAchievementPoints() or 0) >= (asset or 0);
end;

-- 58: IN_LFG_RANDOM_DUNGEON. The live client exposes random proposals and
-- queue IDs, but not a reliable retroactive proof after reload inside an
-- instance, so this tracks from queue/proposal events and otherwise fails
-- closed.
MODIFIER_LEAF_DECODERS[58] = function(ctx)
	return Resolvers.IsInRandomLFGDungeon(ctx);
end;

-- 67: WORLD_STATE_EXPRESSION. Only the expression IDs used by generated
-- Classic/TBC criteria are decoded here. Scoreboard/ownership expressions
-- fail closed when no live world-state source proves them true.
MODIFIER_LEAF_DECODERS[67] = function(ctx, asset, _, _, _, treeID)
	local result = Resolvers.EvaluateKnownWorldStateExpression(ctx, asset);
	if result ~= nil then
		return result;
	end
	if Resolvers.IsKnownWorldStateExpressionAsset and Resolvers.IsKnownWorldStateExpressionAsset(asset) then
		return false;
	end
	return Resolvers.DebugUnsupportedModifier(ctx, 67, asset, treeID);
end;

-- 68: MAP_DIFFICULTY == asset.
MODIFIER_LEAF_DECODERS[68] = function(ctx, asset)
	local difficultyID = Resolvers.GetCurrentInstanceDifficulty(ctx);
	return difficultyID ~= nil and difficultyID == asset;
end;

-- 87: HAS_ACHIEVEMENT_ON_CHARACTER. Used by aggregate seasonal title rows.
MODIFIER_LEAF_DECODERS[87] = function(_, asset)
	asset = tonumber(asset) or 0;
	if asset == 0 then
		return false;
	end
	if Resolvers.ResolveSpecialAchievementState then
		local completed = Resolvers.ResolveSpecialAchievementState(asset);
		if completed ~= nil then
			return completed == true;
		end
	end
	if Private.IsAchievementCompleted and Private.IsAchievementCompleted(asset) == true then
		return true;
	end

	local achievement = ACHIEVEMENT_DATA[asset];
	local titleID = achievement and tonumber(achievement.titleReward);
	return titleID ~= nil and Resolvers.PlayerHasTitle(titleID) == true;
end;

-- 109: TIME_IN_RANGE. Asset/sec are Unix timestamps.
MODIFIER_LEAF_DECODERS[109] = function(ctx, asset, sec)
	local now = type(ctx) == "table" and tonumber(ctx.now) or nil;
	if not now and time then
		now = time();
	end
	asset = tonumber(asset) or 0;
	sec = tonumber(sec) or 0;
	return now ~= nil and asset > 0 and sec > 0 and now >= asset and now <= sec;
end;

-- 289: TIME_EVENT_PASSED. Classic-era clients do not expose generic TimeEvent
-- data, but generated Classic/TBC rows only use known arena-season boundaries.
MODIFIER_LEAF_DECODERS[289] = function(ctx, asset, _, _, _, treeID)
	local result = Resolvers.EvaluateKnownTimeEventPassed(ctx, asset);
	if result ~= nil then
		return result;
	end
	return Resolvers.DebugUnsupportedModifier(ctx, 289, asset, treeID);
end;

local MODIFIER_OP = {
	SINGLE_TRUE = 2,
	SINGLE_FALSE = 3,	
	ALL = 4,
	ANY = 8,
};

local function EvaluateChildren(treeID, ctx, mode)
	local children = MODIFIER_TREE_CHILDREN[treeID];
	if not children or #children == 0 then
		return mode ~= "any"; -- empty AND = true, empty OR = false
	end
	if mode == "any" then
		for _, childID in ipairs(children) do
			if EvaluateModifierTreeNode(childID, ctx) then
				return true;
			end
		end
		return false;
	end
	-- default: AND
	for _, childID in ipairs(children) do
		if not EvaluateModifierTreeNode(childID, ctx) then
			return false;
		end
	end
	return true;
end

EvaluateModifierTreeNode = function(treeID, ctx)
	local node = MODIFIER_TREE_DATA[treeID];
	if not node then
		DebugDataInvariant("missing-modifier-tree:" .. tostring(treeID), "missing modifier tree node " .. tostring(treeID) .. FormatDebugContext(ctx));
		return false;
	end

	local nodeType = node.type;
	if nodeType and nodeType ~= 0 then
		local decoder = MODIFIER_LEAF_DECODERS[nodeType];
		if not decoder then
			DebugDataInvariant("unknown-modifier-leaf:" .. tostring(nodeType) .. ":" .. tostring(treeID), "unknown modifier leaf type " .. tostring(nodeType) .. " in tree " .. tostring(treeID) .. FormatDebugContext(ctx));
			return false; -- unknown leaf condition -> deny (safer than spurious unlock)
		end
		local ok = decoder(ctx or {}, node.asset, node.sec, node.ter, node.amount, treeID);
		if ok == MODIFIER_UNSUPPORTED then
			return false;
		end
		if node.op == MODIFIER_OP.SINGLE_FALSE then
			return not ok;
		end
		return ok and true or false;
	end

	local op = node.op or MODIFIER_OP.ALL;
	if op == MODIFIER_OP.ANY then
		return EvaluateChildren(treeID, ctx, "any");
	elseif op == MODIFIER_OP.SINGLE_FALSE then
		return not EvaluateChildren(treeID, ctx, "all");
	end
	-- SINGLE_TRUE (single child) and ALL collapse to AND
	return EvaluateChildren(treeID, ctx, "all");
end;

EvaluateCriteriaModifier = function(criteria, ctx)
	if not criteria or not criteria.modifierTree or criteria.modifierTree == 0 then
		return true;
	end
	local modifierCtx = ctx or {};
	if type(modifierCtx) == "table" then
		local originalCtx = modifierCtx;
		modifierCtx = {};
		for key, value in pairs(originalCtx) do
			modifierCtx[key] = value;
		end
		modifierCtx.achievementID = modifierCtx.achievementID or ACHIEVEMENT_BY_CRITERIA[criteria.id];
		modifierCtx.criteriaID = criteria.id;
		modifierCtx.criteriaType = criteria.type;
		modifierCtx.assetID = criteria.asset;
	end
	return EvaluateModifierTreeNode(criteria.modifierTree, modifierCtx);
end

if Private.IsDebugBuild and Private.IsDebugBuild() then
local function GetAchievementCriteriaRootID(achievement)
	if not achievement then
		return nil;
	end
	if achievement.criteriaTree and achievement.criteriaTree ~= 0 then
		return achievement.criteriaTree;
	end
	local sharedAchievement = achievement.sharesCriteria and ACHIEVEMENT_DATA[achievement.sharesCriteria];
	if sharedAchievement and sharedAchievement.criteriaTree and sharedAchievement.criteriaTree ~= 0 then
		return sharedAchievement.criteriaTree;
	end
	return nil;
end

local function IncrementDebugScanCounter(report, key)
	report[key] = (report[key] or 0) + 1;
end

local function MarkDebugScanSeen(report, seenKey, value, countKey)
	if not value then
		return false;
	end
	report[seenKey] = report[seenKey] or {};
	if report[seenKey][value] then
		return false;
	end
	report[seenKey][value] = true;
	IncrementDebugScanCounter(report, countKey);
	return true;
end

local function DebugScanModifierTree(treeID, ctx, report, visiting)
	treeID = tonumber(treeID) or 0;
	if treeID == 0 then
		return;
	end

	visiting = visiting or {};
	if visiting[treeID] then
		IncrementDebugScanCounter(report, "modifierTreeCycles");
		DebugDataInvariant("modifier-tree-cycle:" .. tostring(treeID), "modifier tree cycle at node " .. tostring(treeID) .. FormatDebugContext(ctx));
		return;
	end
	visiting[treeID] = true;
	MarkDebugScanSeen(report, "seenModifierTrees", treeID, "modifierTrees");

	local node = MODIFIER_TREE_DATA[treeID];
	if not node then
		IncrementDebugScanCounter(report, "missingModifierTrees");
		DebugDataInvariant("missing-modifier-tree:" .. tostring(treeID), "missing modifier tree node " .. tostring(treeID) .. FormatDebugContext(ctx));
		visiting[treeID] = nil;
		return;
	end

	local nodeType = node.type;
	if nodeType and nodeType ~= 0 then
		IncrementDebugScanCounter(report, "modifierLeaves");
		local decoder = MODIFIER_LEAF_DECODERS[nodeType];
		if not decoder then
			IncrementDebugScanCounter(report, "unknownModifierLeaves");
			DebugDataInvariant("unknown-modifier-leaf:" .. tostring(nodeType) .. ":" .. tostring(treeID), "unknown modifier leaf type " .. tostring(nodeType) .. " in tree " .. tostring(treeID) .. FormatDebugContext(ctx));
		elseif Resolvers.modifierAlwaysUnsupportedTypes and Resolvers.modifierAlwaysUnsupportedTypes[nodeType] then
			IncrementDebugScanCounter(report, "unsupportedModifierLeaves");
			Resolvers.DebugUnsupportedModifier(ctx, nodeType, node.asset, treeID);
		elseif Resolvers.modifierPartiallyUnsupportedTypes and Resolvers.modifierPartiallyUnsupportedTypes[nodeType] then
			local ok, result = pcall(decoder, ctx or {}, node.asset, node.sec, node.ter, node.amount, treeID);
			if not ok then
				IncrementDebugScanCounter(report, "unknownModifierLeaves");
				DebugDataInvariant("modifier-leaf-error:" .. tostring(nodeType) .. ":" .. tostring(treeID), "modifier leaf type " .. tostring(nodeType) .. " errored during debug scan in tree " .. tostring(treeID) .. ": " .. tostring(result) .. FormatDebugContext(ctx));
			elseif result == MODIFIER_UNSUPPORTED then
				IncrementDebugScanCounter(report, "unsupportedModifierLeaves");
			else
				IncrementDebugScanCounter(report, "knownModifierLeaves");
			end
		else
			IncrementDebugScanCounter(report, "knownModifierLeaves");
		end
	end

	for _, childID in ipairs(MODIFIER_TREE_CHILDREN[treeID] or {}) do
		DebugScanModifierTree(childID, ctx, report, visiting);
	end
	visiting[treeID] = nil;
end

local function DebugScanCriteriaTree(achievementID, achievement, criteriaTreeID, report, visiting)
	criteriaTreeID = tonumber(criteriaTreeID) or 0;
	if criteriaTreeID == 0 then
		return;
	end

	visiting = visiting or {};
	if visiting[criteriaTreeID] then
		IncrementDebugScanCounter(report, "criteriaTreeCycles");
		DebugDataInvariant("criteria-tree-cycle:" .. tostring(criteriaTreeID), "criteria tree cycle at node " .. tostring(criteriaTreeID) .. " (achievement=" .. tostring(achievementID) .. ")");
		return;
	end
	visiting[criteriaTreeID] = true;
	MarkDebugScanSeen(report, "seenCriteriaTrees", criteriaTreeID, "criteriaTrees");

	local criteriaTree = CRITERIA_TREE_DATA[criteriaTreeID];
	if not criteriaTree then
		IncrementDebugScanCounter(report, "missingCriteriaTrees");
		DebugDataInvariant("missing-criteria-tree:" .. tostring(criteriaTreeID), "missing criteria tree " .. tostring(criteriaTreeID) .. " (achievement=" .. tostring(achievementID) .. ")");
		visiting[criteriaTreeID] = nil;
		return;
	end

	local criteriaID = criteriaTree.criteriaID;
	if criteriaID and criteriaID ~= 0 then
		local criteria = CRITERIA_DATA[criteriaID];
		if not criteria then
			IncrementDebugScanCounter(report, "missingCriteria");
			DebugDataInvariant("missing-criteria:" .. tostring(criteriaID), "criteria tree " .. tostring(criteriaTreeID) .. " references missing criteria " .. tostring(criteriaID) .. " (achievement=" .. tostring(achievementID) .. ")");
		else
			IncrementDebugScanCounter(report, "criteriaLeaves");
			if criteria.modifierTree and criteria.modifierTree ~= 0 then
				local ctx = {
					achievementID = achievementID,
					achievement = achievement,
					criteriaTreeID = criteriaTreeID,
					criteriaID = criteria.id,
					criteriaType = criteria.type,
					assetID = criteria.asset,
					debugScan = true,
				};
				DebugScanModifierTree(criteria.modifierTree, ctx, report, {});
			end
		end
	end

	for _, childID in ipairs(CRITERIA_TREE_CHILDREN[criteriaTreeID] or {}) do
		DebugScanCriteriaTree(achievementID, achievement, childID, report, visiting);
	end
	visiting[criteriaTreeID] = nil;
end

local function FormatDebugScanSummary(report)
	return string.format("debug scan complete: %d achievements, %d criteria trees, %d criteria leaves, %d modifier trees, %d modifier leaves, %d unsupported, %d unknown, %d missing",
		report.achievements or 0,
		report.criteriaTrees or 0,
		report.criteriaLeaves or 0,
		report.modifierTrees or 0,
		report.modifierLeaves or 0,
		report.unsupportedModifierLeaves or 0,
		report.unknownModifierLeaves or 0,
		(report.missingCriteriaTrees or 0) + (report.missingCriteria or 0) + (report.missingModifierTrees or 0));
end

local function RunDebugEvaluateAllAchievements(options)
	options = type(options) == "table" and options or {};
	local report = {
		achievements = 0,
		criteriaTrees = 0,
		criteriaLeaves = 0,
		modifierTrees = 0,
		modifierLeaves = 0,
		knownModifierLeaves = 0,
		unsupportedModifierLeaves = 0,
		unknownModifierLeaves = 0,
		missingCriteriaTrees = 0,
		missingCriteria = 0,
		missingModifierTrees = 0,
		criteriaTreeCycles = 0,
		modifierTreeCycles = 0,
	};

	if options.resetWarningCache ~= false then
		Private.debugMessages = {};
	end

	if Private.DebugMessage then
		Private.DebugMessage("debug scan starting: all generated achievements");
	end

	local achievementIDs = {};
	for achievementID in pairs(ACHIEVEMENT_DATA) do
		tinsert(achievementIDs, achievementID);
	end
	table.sort(achievementIDs);

	for _, achievementID in ipairs(achievementIDs) do
		local achievement = ACHIEVEMENT_DATA[achievementID];
		IncrementDebugScanCounter(report, "achievements");
		local criteriaTreeID = GetAchievementCriteriaRootID(achievement);
		if criteriaTreeID and criteriaTreeID ~= 0 then
			DebugScanCriteriaTree(achievementID, achievement, criteriaTreeID, report, {});
		else
			IncrementDebugScanCounter(report, "achievementsWithoutCriteria");
		end
	end

	report.summary = FormatDebugScanSummary(report);
	if Private.DebugMessage then
		Private.DebugMessage(report.summary);
	end
	report.seenCriteriaTrees = nil;
	report.seenModifierTrees = nil;
	return report;
end

function Resolvers.DebugEvaluateAllAchievements(options)
	options = type(options) == "table" and options or {};
	if options.forceLogging == false or not Private.WithDebugLogging then
		return RunDebugEvaluateAllAchievements(options);
	end
	return Private.WithDebugLogging(function()
		return RunDebugEvaluateAllAchievements(options);
	end);
end
end

Resolvers.EvaluateModifierTree = EvaluateModifierTreeNode;
Resolvers.EvaluateCriteriaModifier = EvaluateCriteriaModifier;

-- ============================================================================
-- Per-criterion event recording (for criteria with modifier trees/start events)
-- ============================================================================
-- Walks all criteria of a given type whose asset matches (or is 0/wildcard),
-- evaluates each criterion's start gate and modifier tree against ctx, and
-- increments per-criterion progress for those that pass. This is parallel to
-- the shared per-asset bucket used for ungated criteria.

local recentCriteriaEvents = {};
local CRITERIA_EVENT_DEDUPE_WINDOW = 0.5;

local function MatchesCriteriaAsset(criteria, assetID, criteriaType)
	if criteriaType == CRITERIA_TYPE.EQUIP_ITEM_IN_SLOT then
		return (tonumber(criteria.asset) or 0) == (tonumber(assetID) or 0);
	end
	if not criteria.asset or criteria.asset == 0 then
		return true; -- wildcard criterion matches any asset
	end
	if not assetID or assetID == 0 then
		return false;
	end
	return criteria.asset == assetID;
end

function Resolvers.CriteriaTypeAssetAllowsDecrement(criteriaType, assetID)
	for _, criteria in ipairs(Resolvers.GetRecordableCriteriaByType(criteriaType)) do
		if criteria.type == criteriaType and MatchesCriteriaAsset(criteria, assetID, criteriaType) and Resolvers.HasCriteriaFlag(criteria, CRITERIA_FLAGS.ALLOW_DECREMENT) then
			return true;
		end
	end
	return false;
end

RecordCriteriaEvent = function(criteriaType, assetID, ctx, dedupeKey, amount)
	criteriaType = tonumber(criteriaType);
	assetID = tonumber(assetID) or 0;
	if not criteriaType then
		return false;
	end

	local recorded = false;
	local now = GetTime();
	local incrementAmount = tonumber(amount) or (ctx and tonumber(ctx.criteriaAmount)) or 1;
	if incrementAmount <= 0 then
		return false;
	end

	if dedupeKey then
		local key = criteriaType .. ":" .. tostring(assetID) .. ":" .. tostring(dedupeKey);
		local lastAt = recentCriteriaEvents[key];
		if lastAt and now - lastAt < CRITERIA_EVENT_DEDUPE_WINDOW then
			return false;
		end
		if not lastAt then
			-- Keys past the dedupe window are never read again; sweep them once the table grows.
			local count = (Resolvers.recentCriteriaEventCount or 0) + 1;
			if count > 500 then
				count = 1;
				for otherKey, at in pairs(recentCriteriaEvents) do
					if now - at >= CRITERIA_EVENT_DEDUPE_WINDOW then
						recentCriteriaEvents[otherKey] = nil;
					else
						count = count + 1;
					end
				end
			end
			Resolvers.recentCriteriaEventCount = count;
		end
		recentCriteriaEvents[key] = now;
	end

	local characterName = GetProgressCharacterName();
	local credited = ctx and ctx.creditedCriteria;
	for _, criteria in ipairs(Resolvers.GetPerCriteriaRecordableCriteriaByType(criteriaType)) do
		if (not credited or not credited[criteria.id]) and MatchesCriteriaAsset(criteria, assetID, criteriaType)
			and Resolvers.CriteriaAttemptActive(criteria)
			and EvaluateCriteriaModifier(criteria, ctx)
		then
			Resolvers.IncrementCriteriaProgress(criteria.id, incrementAmount, nil, characterName);
			if credited then credited[criteria.id] = true; end
			recorded = true;
		end
	end
	return recorded;
end

Resolvers.RecordCriteriaEvent = RecordCriteriaEvent;

function Resolvers.RecordCriteriaProgress(criteriaType, assetID, amount, ctx, dedupeKey)
	assetID = tonumber(assetID) or 0;
	amount = tonumber(amount) or 1;
	if amount <= 0 then
		return false;
	end

	local recorded = false;
	Resolvers.IncrementCriteriaAssetProgress(criteriaType, assetID, amount, nil, GetProgressCharacterName());
	recorded = true;
	if RecordCriteriaEvent then
		ctx = ctx or {};
		ctx.criteriaAmount = amount;
		recorded = RecordCriteriaEvent(criteriaType, assetID, ctx, dedupeKey, amount) or recorded;
	end
	return recorded;
end

function Resolvers.RecordLoginCriteria()
	local ctx = {
		mapID = GetCurrentMapID(),
		zoneAreaID = GetCurrentZoneAreaID and GetCurrentZoneAreaID() or nil,
		sourceRaceID = GetPlayerRaceID and GetPlayerRaceID() or nil,
	};
	return Resolvers.RecordCriteriaProgress(CRITERIA_TYPE.LOGIN, 0, 1, ctx, "login");
end

BuildKillCombatContext = function(sourceGUID, sourceFlags, destGUID, destFlags, creatureID)
	local destIsPlayer = false;
	if destFlags and COMBATLOG_OBJECT_TYPE_PLAYER and HasFlag(destFlags, COMBATLOG_OBJECT_TYPE_PLAYER) then
		destIsPlayer = true;
	end
	local targetUnit = ResolveUnitTokenForGUID(destGUID);
	local targetFacts = targetUnit and Resolvers.CacheTargetFacts(destGUID, targetUnit, destFlags, creatureID) or Resolvers.GetCachedTargetFacts(destGUID);
	if not targetFacts and destGUID then
		targetFacts = Resolvers.CacheTargetFacts(destGUID, nil, destFlags, creatureID);
	end
	local targetRaceID = targetFacts and targetFacts.raceID or nil;
	local targetClassID = targetFacts and targetFacts.classID or nil;
	local creature = creatureID and Resolvers.creatures and Resolvers.creatures[creatureID] or nil;
	local targetIsEnemy = targetFacts and targetFacts.isEnemy or nil;
	if destFlags and COMBATLOG_OBJECT_REACTION_HOSTILE then
		targetIsEnemy = HasFlag(destFlags, COMBATLOG_OBJECT_REACTION_HOSTILE);
	end
	return {
		sourceGUID = sourceGUID,
		sourceFlags = sourceFlags,
		destGUID = destGUID,
		destFlags = destFlags,
		creatureID = creatureID,
		targetUnit = targetUnit,
		targetFacts = targetFacts,
		mapID = GetCurrentMapID(),
		zoneAreaID = GetCurrentZoneAreaID(),
		creatureTypeID = (targetFacts and targetFacts.creatureTypeID) or (creature and creature.type) or nil,
		creatureClassification = (targetFacts and targetFacts.creatureClassification) or (creature and creature.classification) or nil,
		sourceRaceID = GetPlayerRaceID(),
		targetRaceID = targetRaceID,
		targetClassID = targetClassID,
		targetLevel = targetFacts and targetFacts.level or nil,
		targetSex = targetFacts and targetFacts.sex or nil,
		targetIsMounted = targetFacts and targetFacts.isMounted or nil,
		targetIsPlayer = destIsPlayer or (targetFacts and targetFacts.isPlayer == true),
		targetIsDead = true,
		targetIsEnemy = targetIsEnemy,
	};
end

function Resolvers.RecordRecentPlayerDamageSource(sourceGUID, sourceFlags)
	if not sourceGUID then
		return false;
	end

	local creatureID = GetCreatureIDFromGUID(sourceGUID);
	if not creatureID or creatureID == 0 then
		return false;
	end

	Private.state = Private.state or {};
	Private.state.lastPlayerDamageCreature = {
		creatureID = creatureID,
		sourceGUID = sourceGUID,
		sourceFlags = sourceFlags,
		at = Resolvers.GetNow(),
	};
	return true;
end

function Resolvers.RecordPlayerKilledByCreature()
	Private.state = Private.state or {};
	local recent = Private.state.lastPlayerDamageCreature;
	if not recent or not recent.creatureID or (Resolvers.GetNow() - (recent.at or 0)) > 10 then
		return false;
	end

	local ctx = BuildKillCombatContext(recent.sourceGUID, recent.sourceFlags, nil, nil, recent.creatureID);
	local recorded = RecordCriteriaEvent(CRITERIA_TYPE.GET_KILLED_BY_CREATURE, recent.creatureID, ctx, "killed-by-" .. tostring(recent.creatureID));
	Private.state.lastPlayerDamageCreature = nil;
	return recorded;
end

-- Player kills (Era/TBC): killing blows come from PARTY_KILL, honorable kills from the server's honor message.
do
	local PLAYER_KILL_WINDOW = 10;
	local RACE_FACTION = {
		[1] = "Alliance", [3] = "Alliance", [4] = "Alliance", [7] = "Alliance", [11] = "Alliance",
		[2] = "Horde", [5] = "Horde", [6] = "Horde", [8] = "Horde", [10] = "Horde",
	};
	local HONOR_GAIN_GLOBALS = { "COMBATLOG_HONORGAIN", "COMBATLOG_HONORGAIN_NO_RANK", "COMBATLOG_HONORGAIN_EXHAUSTION1", "COMBATLOG_HONORGAIN_NO_RANK_EXHAUSTION1" };
	local honorGainPatterns;

	local function GetPlayerKillState()
		Private.state = Private.state or {};
		local killState = Private.state.playerKills;
		if not killState then
			killState = { deaths = {}, pendingHonor = {}, killingBlows = {}, ownKills = {}, honored = {}, killCredited = {} };
			Private.state.playerKills = killState;
		end
		local now = GetTime();
		for _, list in ipairs({ killState.deaths, killState.pendingHonor }) do
			for index = #list, 1, -1 do
				if now - list[index].at > PLAYER_KILL_WINDOW then
					table.remove(list, index);
				end
			end
		end
		for _, entries in ipairs({ killState.killingBlows, killState.ownKills, killState.honored, killState.killCredited }) do
			for guid, entry in pairs(entries) do
				if now - (type(entry) == "table" and entry.at or entry) > PLAYER_KILL_WINDOW then
					entries[guid] = nil;
				end
			end
		end
		return killState, now;
	end

	local function IsHostilePlayerGUID(guid, flags)
		return not Private.IsSecret(guid) and not Private.IsSecret(flags) and type(guid) == "string" and string.sub(guid, 1, 7) == "Player-"
			and guid ~= UnitGUID("player") and type(flags) == "number"
			and HasFlag(flags, COMBATLOG_OBJECT_TYPE_PLAYER or 0x00000400) and HasFlag(flags, COMBATLOG_OBJECT_REACTION_HOSTILE or 0x00000040);
	end

	local function IsGroupMemberGUID(guid)
		local prefix, count = "party", 4;
		if IsInRaid() then
			prefix, count = "raid", 40;
		end
		for index = 1, count do
			local memberGUID = UnitGUID(prefix .. index);
			if not Private.IsSecret(memberGUID) and memberGUID == guid then
				return true;
			end
		end
		return false;
	end

	local function CompletePlayerKillContext(ctx)
		if not ctx.targetRaceID or not ctx.targetClassID then
			local raceID, classID = Resolvers.GetRaceAndClassIDFromGUID(ctx.destGUID);
			ctx.targetRaceID = ctx.targetRaceID or raceID;
			ctx.targetClassID = ctx.targetClassID or classID;
		end
		if not ctx.targetUnit then
			ctx.targetIsMounted = nil;
		end
		return ctx;
	end

	-- Charmed allies, same-faction FFA victims and unknown races never count; arenas only need a hostile non-member.
	local function IsEnemyPlayerVictim(ctx)
		if not IsHostilePlayerGUID(ctx.destGUID, ctx.destFlags) or IsGroupMemberGUID(ctx.destGUID) then
			return false;
		end
		local _, instanceType = GetInstanceInfo();
		if not Private.IsSecret(instanceType) and instanceType == "arena" then
			return true;
		end
		local playerFaction = UnitFactionGroup("player");
		local victimFaction = ctx.targetRaceID and RACE_FACTION[ctx.targetRaceID];
		return victimFaction ~= nil and (playerFaction == "Alliance" or playerFaction == "Horde") and victimFaction ~= playerFaction;
	end

	local function RecordPlayerKillEvent(refreshTypes, criteriaType, assetID, ctx)
		if assetID and RecordCriteriaEvent(criteriaType, assetID, ctx) then
			return Resolvers.MarkCriteriaRefreshType(refreshTypes, criteriaType);
		end
		return refreshTypes;
	end

	local function RecordHonorableKillingBlow(refreshTypes, ctx)
		refreshTypes = RecordPlayerKillEvent(refreshTypes, CRITERIA_TYPE.KILLING_BLOW_TO_CLASS, ctx.targetClassID, ctx);
		return RecordPlayerKillEvent(refreshTypes, CRITERIA_TYPE.KILLING_BLOW_TO_RACE, ctx.targetRaceID, ctx);
	end

	local function RecordPlayerKillCredit(killState, refreshTypes, ctx, now)
		if killState.killCredited[ctx.destGUID] then
			return refreshTypes;
		end
		killState.killCredited[ctx.destGUID] = now;
		return RecordPlayerKillEvent(refreshTypes, CRITERIA_TYPE.KILL_PLAYER_NO_HONOR_CHECK, 0, ctx);
	end

	function Resolvers.RecordKillInPlayerArea(refreshTypes, ctx)
		local seen = {};
		for _, criteria in ipairs(Resolvers.GetPerCriteriaRecordableCriteriaByType(CRITERIA_TYPE.KILL_PLAYER_IN_AREA)) do
			local areaID = tonumber(criteria.asset) or 0;
			if areaID ~= 0 and not seen[areaID] then
				seen[areaID] = true;
				if Resolvers.PlayerIsInArea(areaID, true) then
					refreshTypes = RecordPlayerKillEvent(refreshTypes, CRITERIA_TYPE.KILL_PLAYER_IN_AREA, areaID, ctx);
				end
			end
		end
		return refreshTypes;
	end

	function Resolvers.RecordOwnPlayerKill(ctx)
		if UnitIsDeadOrGhost("player") or not IsEnemyPlayerVictim(CompletePlayerKillContext(ctx)) then
			return nil;
		end
		local killState, now = GetPlayerKillState();
		if killState.killingBlows[ctx.destGUID] then
			return nil;
		end
		killState.killingBlows[ctx.destGUID] = now;
		Resolvers.RecordCriteriaStart(CRITERIA_START_EVENT.KILL_PLAYER, 0);
		local refreshTypes = RecordPlayerKillEvent(nil, CRITERIA_TYPE.KILLING_BLOW, 0, ctx);
		refreshTypes = RecordPlayerKillCredit(killState, refreshTypes, ctx, now);
		if killState.honored[ctx.destGUID] then
			refreshTypes = RecordHonorableKillingBlow(refreshTypes, ctx);
		else
			killState.ownKills[ctx.destGUID] = { at = now, ctx = ctx };
		end
		return refreshTypes;
	end

	local function CreditHonorableKill(killState, refreshTypes, death, now)
		if killState.honored[death.guid] then
			return refreshTypes;
		end
		killState.honored[death.guid] = now;
		local ctx = CompletePlayerKillContext(BuildKillCombatContext(UnitGUID("player"), nil, death.guid, death.flags, nil));
		refreshTypes = RecordPlayerKillEvent(refreshTypes, CRITERIA_TYPE.HONORABLE_KILL, 0, ctx);
		refreshTypes = Resolvers.RecordKillInPlayerArea(refreshTypes, ctx);
		refreshTypes = RecordPlayerKillCredit(killState, refreshTypes, ctx, now);
		local ownKill = killState.ownKills[death.guid];
		if ownKill then
			killState.ownKills[death.guid] = nil;
			refreshTypes = RecordHonorableKillingBlow(refreshTypes, ownKill.ctx);
		end
		return refreshTypes;
	end

	local function ShortPlayerName(name)
		return (string.gsub(name, "%-.*$", ""));
	end

	-- Grey victims give no honor; skip only those grey by both the server formula and the client's colouring.
	local function IsGreyVictim(guid)
		local facts = Resolvers.GetCachedTargetFacts(guid);
		local level, playerLevel = facts and tonumber(facts.level), tonumber(UnitLevel("player"));
		if not level or not playerLevel or playerLevel <= 5 then
			return false;
		end
		local greyLevel = playerLevel <= 39 and playerLevel - 5 - math.floor(playerLevel / 10) or playerLevel <= 59 and playerLevel - 1 - math.floor(playerLevel / 5) or playerLevel - 9;
		local greenRange = type(GetQuestGreenRange) == "function" and tonumber(GetQuestGreenRange()) or nil;
		if greenRange then
			greyLevel = math.min(greyLevel, playerLevel - greenRange - 1);
		end
		return level <= greyLevel;
	end
	Resolvers.IsGreyVictim = IsGreyVictim;

	local function FindRecentPlayerDeath(killState, name, at)
		local base, realm = name:match("^([^%-]+)%-(.+)$");
		local localName = realm and Private.IsLocalRealm(realm) and base;
		local found;
		for _, death in ipairs(killState.deaths) do
			if not death.grey and math.abs(death.at - at) <= PLAYER_KILL_WINDOW
				and (death.name == name or death.name == localName or (not realm and ShortPlayerName(death.name) == name)) then
				if found and found.guid ~= death.guid then return nil; end
				found = death;
			end
		end
		return found;
	end

	local function ResolvePendingHonorKills(killState, now)
		local refreshTypes;
		for index = #killState.pendingHonor, 1, -1 do
			local pending = killState.pendingHonor[index];
			local death = FindRecentPlayerDeath(killState, pending.name, pending.at);
			if death then
				table.remove(killState.pendingHonor, index);
				refreshTypes = CreditHonorableKill(killState, refreshTypes, death, now);
			end
		end
		return Resolvers.ScheduleCriteriaTypesRefresh(refreshTypes, true, 0.15, "honor-kill");
	end

	function Resolvers.NotePlayerDeath(guid, name, flags)
		if not IsHostilePlayerGUID(guid, flags) or Private.IsSecret(name) or type(name) ~= "string" or name == "" then
			return false;
		end
		local killState, now = GetPlayerKillState();
		killState.deaths[#killState.deaths + 1] = { guid = guid, name = name, flags = flags, at = now, grey = IsGreyVictim(guid) };
		return ResolvePendingHonorKills(killState, now);
	end

	function Resolvers.RecordHonorGainCriteria(message)
		if Private.IsSecret(message) or type(message) ~= "string" then
			return false;
		end
		if not honorGainPatterns then
			honorGainPatterns = {};
			for _, globalName in ipairs(HONOR_GAIN_GLOBALS) do
				local pattern, roles = Resolvers.BuildChatFormatPattern(_G[globalName], { [1] = "victim" });
				if pattern then
					honorGainPatterns[#honorGainPatterns + 1] = { pattern = pattern, roles = roles };
				end
			end
		end
		for _, entry in ipairs(honorGainPatterns) do
			local victim = Resolvers.ReadPatternCaptures(entry.roles, string.match(message, entry.pattern)).victim;
			if victim and victim ~= "" then
				local killState, now = GetPlayerKillState();
				killState.pendingHonor[#killState.pendingHonor + 1] = { name = victim, at = now };
				return ResolvePendingHonorKills(killState, now);
			end
		end
		return false;
	end
end

local function HandleCombatLogCriteria()
	if type(CombatLogGetCurrentEventInfo) ~= "function" then
		return;
	end
	local _, subevent, _, sourceGUID, _, sourceFlags, _, destGUID, destName, destFlags, _, eventArg1, _, _, eventArg4, eventArg5 = CombatLogGetCurrentEventInfo();

	-- Soul of Iron Naxx tracking is the only consumer that cares about lines
	-- where the player is not involved (boss-vs-other-raider), but it is gated
	-- behind IsCurrentNaxxramas() which is false on Era, so it stays cheap.
	if Resolvers.RecordSoulOfIronNaxxCombatLog and Resolvers.RecordSoulOfIronNaxxCombatLog(subevent, sourceGUID, sourceFlags, destGUID, destFlags) then
		if Achievements.ScheduleCriteriaRefresh then
			Achievements.ScheduleCriteriaRefresh(true, 0.75, "combat-log");
		elseif Achievements.RefreshCriteriaAchievements then
			Achievements.RefreshCriteriaAchievements(true);
		end
		return true;
	end

	if subevent == "UNIT_DIED" then
		Resolvers.NotePlayerDeath(destGUID, destName, destFlags);
	end

	-- Cheap relevance gate: every combat-log line that matters to a criterion
	-- involves either the player/group as the source (MINE/PARTY/RAID) or the
	-- player as the destination (MINE). In a raid the combat log fires thousands
	-- of lines per second for unrelated actors, so bail before any context
	-- building to keep stutters down. Flag affiliation can occasionally be unset
	-- for the player while the GUID still matches, so keep a GUID fallback.
	local sourceMask = Resolvers.combatSourceMask;
	if not sourceMask then
		sourceMask = bit.bor(
			COMBATLOG_OBJECT_AFFILIATION_MINE or 0x00000001,
			COMBATLOG_OBJECT_AFFILIATION_PARTY or 0x00000002,
			COMBATLOG_OBJECT_AFFILIATION_RAID or 0x00000004
		);
		Resolvers.combatSourceMask = sourceMask;
	end
	local destMask = COMBATLOG_OBJECT_AFFILIATION_MINE or 0x00000001;
	local relevant = (sourceFlags and bit.band(sourceFlags, sourceMask) ~= 0)
		or (destFlags and bit.band(destFlags, destMask) ~= 0);
	if not relevant then
		local playerGUID = Resolvers.GetPlayerGUID();
		relevant = playerGUID ~= nil and (sourceGUID == playerGUID or destGUID == playerGUID);
	end
	if not relevant then
		return false;
	end

	local spellID = eventArg1;
	local environmentalType;
	local damageAmount;
	local healingAmount;
	local recorded = false;
	local refreshTypes;
	local refreshDelay = 0.75;
	local needsFullRefresh = false;
	if subevent == "SWING_DAMAGE" then
		spellID = nil;
		damageAmount = tonumber(eventArg1) or 0;
	elseif subevent == "RANGE_DAMAGE" or subevent == "SPELL_DAMAGE" or subevent == "SPELL_PERIODIC_DAMAGE" or subevent == "DAMAGE_SHIELD" or subevent == "DAMAGE_SPLIT" then
		damageAmount = tonumber(eventArg4) or 0;
	elseif subevent == "SPELL_HEAL" or subevent == "SPELL_PERIODIC_HEAL" then
		local overhealing = tonumber(eventArg5) or 0;
		healingAmount = math.max(0, (tonumber(eventArg4) or 0) - overhealing);
	elseif subevent == "ENVIRONMENTAL_DAMAGE" then
		spellID = nil;
		environmentalType = eventArg1;
		local environmentalDamageAmount = select(13, CombatLogGetCurrentEventInfo());
		damageAmount = tonumber(environmentalDamageAmount) or 0;
	end

	if DestIsPlayer(destGUID, destFlags) and sourceGUID and sourceGUID ~= "" and (string.find(subevent or "", "_DAMAGE") or subevent == "SWING_DAMAGE" or subevent == "RANGE_DAMAGE") then
		Resolvers.RecordRecentPlayerDamageSource(sourceGUID, sourceFlags);
		if sourceFlags and COMBATLOG_OBJECT_TYPE_PLAYER and HasFlag(sourceFlags, COMBATLOG_OBJECT_TYPE_PLAYER) then
			Private.state = Private.state or {};
			Private.state.lastPlayerDamagePlayer = {
				at = Resolvers.GetNow(),
				sourceGUID = sourceGUID,
				sourceFlags = sourceFlags,
				destGUID = destGUID,
				sourceIsEnemy = sourceFlags and COMBATLOG_OBJECT_REACTION_HOSTILE and HasFlag(sourceFlags, COMBATLOG_OBJECT_REACTION_HOSTILE) or false,
			};
		end
	end

	-- A miss still builds the context: it caches the target's facts for a later kill.
	if ((damageAmount and damageAmount > 0) or (healingAmount and healingAmount > 0) or (subevent and string.sub(subevent, -7) == "_MISSED")) and SourceIsPlayerControlled(sourceGUID, sourceFlags) then
		local ctx = BuildKillCombatContext(sourceGUID, sourceFlags, destGUID, destFlags, GetCreatureIDFromGUID(destGUID));
		if damageAmount and damageAmount > 0 then
			if Resolvers.RecordCriteriaProgress(CRITERIA_TYPE.DAMAGE_DEALT, 0, damageAmount, ctx, nil) then
				recorded = true;
				refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.DAMAGE_DEALT);
			end
			if Resolvers.SetCriteriaAssetProgressMax(CRITERIA_TYPE.HIGHEST_DAMAGE_IN_SINGLE_ABILITY, 0, damageAmount, GetProgressCharacterName()) then
				recorded = true;
				refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.HIGHEST_DAMAGE_IN_SINGLE_ABILITY);
			end
		end
		if healingAmount and healingAmount > 0 then
			if Resolvers.RecordCriteriaProgress(CRITERIA_TYPE.HEALING_DONE, 0, healingAmount, ctx, nil) then
				recorded = true;
				refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.HEALING_DONE);
			end
			if Resolvers.SetCriteriaAssetProgressMax(CRITERIA_TYPE.LARGEST_HEAL_CAST, 0, healingAmount, GetProgressCharacterName()) then
				recorded = true;
				refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.LARGEST_HEAL_CAST);
			end
		end
	end

	if DestIsPlayer(destGUID, destFlags) then
		if damageAmount and damageAmount > 0 then
			if Resolvers.RecordCriteriaProgress(CRITERIA_TYPE.TOTAL_DAMAGE_TAKEN, 0, damageAmount, {}, nil) then
				recorded = true;
				refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.TOTAL_DAMAGE_TAKEN);
			end
			if Resolvers.SetCriteriaAssetProgressMax(CRITERIA_TYPE.MOST_DAMAGE_TAKEN_IN_SINGLE_HIT, 0, damageAmount, GetProgressCharacterName()) then
				recorded = true;
				refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.MOST_DAMAGE_TAKEN_IN_SINGLE_HIT);
			end
		end
		if healingAmount and healingAmount > 0 then
			if Resolvers.RecordCriteriaProgress(CRITERIA_TYPE.TOTAL_HEALING_RECEIVED, 0, healingAmount, {}, nil) then
				recorded = true;
				refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.TOTAL_HEALING_RECEIVED);
			end
			if Resolvers.SetCriteriaAssetProgressMax(CRITERIA_TYPE.LARGEST_HEAL_RECEIVED, 0, healingAmount, GetProgressCharacterName()) then
				recorded = true;
				refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.LARGEST_HEAL_RECEIVED);
			end
		end
	end

	if subevent == "PARTY_KILL" and SourceIsPlayerGroup(sourceGUID, sourceFlags) then
		local creatureID = GetCreatureIDFromGUID(destGUID);
		local ctx = BuildKillCombatContext(sourceGUID, sourceFlags, destGUID, destFlags, creatureID);
		if Resolvers.RecordSoulOfIronBossKill(creatureID) then
			recorded = true;
			needsFullRefresh = true;
		end
		Resolvers.RecordCriteriaStart(CRITERIA_START_EVENT.KILL_NPC, creatureID);
		if RecordCombatCriteriaAsset(CRITERIA_TYPE.KILL_NPC, creatureID, 1) then
			recorded = true;
			refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.KILL_NPC);
			refreshDelay = 0.15;
		end
		if RecordCriteriaEvent(CRITERIA_TYPE.KILL_NPC, creatureID, ctx) then
			recorded = true;
			refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.KILL_NPC);
			refreshDelay = 0.15;
		end
		if creatureID then
			if RecordCriteriaEvent(CRITERIA_TYPE.KILL_ANY_NPC, 0, ctx) then
				recorded = true;
				refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.KILL_ANY_NPC);
				refreshDelay = 0.15;
			end
		end
		if SourceIsPlayerControlled(sourceGUID, sourceFlags) then
			for criteriaType in pairs(Resolvers.RecordOwnPlayerKill(ctx) or {}) do
				recorded = true;
				refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, criteriaType);
				refreshDelay = 0.15;
			end
		end
		Resolvers.NotePlayerDeath(destGUID, destName, destFlags);
	elseif subevent == "SPELL_CAST_SUCCESS" and SourceIsPlayerControlled(sourceGUID, sourceFlags) then
		Resolvers.RecordCriteriaStart(CRITERIA_START_EVENT.CAST_SPELL, spellID);
		Resolvers.RecordCriteriaFail(CRITERIA_FAIL_EVENT.CAST_SPELL, spellID);
		if RecordCombatCriteriaAsset(CRITERIA_TYPE.CAST_SPELL, spellID, 1, 0.05) then
			recorded = true;
			refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.CAST_SPELL);
			refreshDelay = 0.15;
		end
		if RecordCriteriaEvent(CRITERIA_TYPE.CAST_SPELL, spellID, BuildKillCombatContext(sourceGUID, sourceFlags, destGUID, destFlags, GetCreatureIDFromGUID(destGUID)), "cast-" .. tostring(spellID)) then
			recorded = true;
			refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.CAST_SPELL);
			refreshDelay = 0.15;
		end
		if spellID and destGUID and destGUID ~= "" then
			local ctx = BuildKillCombatContext(sourceGUID, sourceFlags, destGUID, destFlags, GetCreatureIDFromGUID(destGUID));
			if RecordCriteriaEvent(CRITERIA_TYPE.LAND_TARGETED_SPELL, spellID, ctx) then
				recorded = true;
				refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.LAND_TARGETED_SPELL);
				refreshDelay = 0.15;
			end
		end
	elseif subevent == "ENVIRONMENTAL_DAMAGE" and DestIsPlayer(destGUID, destFlags) then
		if Resolvers.RecordEnvironmentalDamage(environmentalType) and lastEnvironmentalDamageType == "FALLING" then
			if Resolvers.RecordSurvivedFallDamage(damageAmount) then
				recorded = true;
				refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.MAX_DISTANCE_FALLEN_WITHOUT_DYING);
				refreshDelay = 0.35;
			end
		end
	end

	if spellID and INCOMING_SPELL_EVENTS[subevent] and DestIsPlayer(destGUID, destFlags) then
		Resolvers.RecordCriteriaStart(CRITERIA_START_EVENT.HAVE_SPELL_CAST_ON_YOU, spellID);
		Resolvers.RecordCriteriaFail(CRITERIA_FAIL_EVENT.HAVE_SPELL_CAST_ON_YOU, spellID);
		if RecordCombatCriteriaAsset(CRITERIA_TYPE.HAVE_SPELL_CAST_ON_YOU, spellID, 1, 0.2) then
			recorded = true;
			refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.HAVE_SPELL_CAST_ON_YOU);
			refreshDelay = 0.15;
		end
		if RecordCriteriaEvent(CRITERIA_TYPE.HAVE_SPELL_CAST_ON_YOU, spellID, BuildKillCombatContext(sourceGUID, sourceFlags, destGUID, destFlags, GetCreatureIDFromGUID(sourceGUID)), "incoming-" .. tostring(spellID)) then
			recorded = true;
			refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.HAVE_SPELL_CAST_ON_YOU);
			refreshDelay = 0.15;
		end
	end

	if recorded and needsFullRefresh then
		if Achievements.ScheduleCriteriaRefresh then
			Achievements.ScheduleCriteriaRefresh(true, refreshDelay, "combat-log");
		elseif Achievements.RefreshCriteriaAchievements then
			Achievements.RefreshCriteriaAchievements(true);
		end
	elseif recorded then
		Resolvers.ScheduleCriteriaTypesRefresh(refreshTypes, true, refreshDelay, "combat-log");
	end

	return recorded;
end

local function GetGenericEmoteCriteriaByName()
	if genericEmoteCriteriaByName then
		return genericEmoteCriteriaByName;
	end

	genericEmoteCriteriaByName = {};
	for _, criteria in pairs(CRITERIA_DATA) do
		if Resolvers.IsClientRecordableCriteria(criteria) and not Resolvers.UsesPerCriteriaProgress(criteria) and criteria.type == CRITERIA_TYPE.EMOTE and criteria.asset and criteria.asset ~= 0 and criteria.modifierTree == 0 then
			local emote = emotes[criteria.asset];
			if emote and emote.name and emote.name ~= "" then
				local emoteName = string.upper(emote.name);
				genericEmoteCriteriaByName[emoteName] = genericEmoteCriteriaByName[emoteName] or {};
				tinsert(genericEmoteCriteriaByName[emoteName], criteria.id);
			end
		end
	end

	return genericEmoteCriteriaByName;
end

-- Parallel cache: gated emote criteria, keyed by emote token name. These need
-- per-criterion state/context so they cannot be incremented blind like the
-- ungated counters.
local gatedEmoteCriteriaByName;
local function GetGatedEmoteCriteriaByName()
	if gatedEmoteCriteriaByName then
		return gatedEmoteCriteriaByName;
	end

	gatedEmoteCriteriaByName = {};
	for _, criteria in pairs(CRITERIA_DATA) do
		if Resolvers.IsClientRecordableCriteria(criteria) and Resolvers.UsesPerCriteriaProgress(criteria) and criteria.type == CRITERIA_TYPE.EMOTE and criteria.asset and criteria.asset ~= 0 then
			local emote = emotes[criteria.asset];
			if emote and emote.name and emote.name ~= "" then
				local emoteName = string.upper(emote.name);
				gatedEmoteCriteriaByName[emoteName] = gatedEmoteCriteriaByName[emoteName] or {};
				tinsert(gatedEmoteCriteriaByName[emoteName], criteria);
			end
		end
	end

	return gatedEmoteCriteriaByName;
end

function Resolvers.GetSingleTargetCreatureModifierAsset(treeID, visiting)
	treeID = tonumber(treeID) or 0;
	if treeID == 0 then
		return nil;
	end
	visiting = visiting or {};
	if visiting[treeID] then
		return nil;
	end

	local node = MODIFIER_TREE_DATA[treeID];
	if not node then
		return nil;
	end

	visiting[treeID] = true;
	local matchedAsset;
	local leafCount = 0;
	if node.type and node.type ~= 0 then
		if node.type ~= 4 then
			visiting[treeID] = nil;
			return nil;
		end
		matchedAsset = tonumber(node.asset) or 0;
		leafCount = 1;
	end

	for _, childID in ipairs(MODIFIER_TREE_CHILDREN[treeID] or {}) do
		local childAsset, childLeafCount = Resolvers.GetSingleTargetCreatureModifierAsset(childID, visiting);
		if not childAsset or childAsset == 0 or (matchedAsset and childAsset ~= matchedAsset) then
			visiting[treeID] = nil;
			return nil;
		end
		matchedAsset = childAsset;
		leafCount = leafCount + (childLeafCount or 0);
		if leafCount > 1 then
			visiting[treeID] = nil;
			return nil;
		end
	end

	visiting[treeID] = nil;
	if leafCount == 1 and matchedAsset and matchedAsset ~= 0 then
		return matchedAsset, leafCount;
	end
	return nil;
end

function Resolvers.GetEmoteTargetCriteriaByName()
	if Resolvers.emoteTargetCriteriaByName then
		return Resolvers.emoteTargetCriteriaByName;
	end

	local cache = {};
	for criteriaTreeID, criteriaTree in pairs(CRITERIA_TREE_DATA) do
		local criteria = criteriaTree.criteriaID and CRITERIA_DATA[criteriaTree.criteriaID] or nil;
		if criteria and Resolvers.IsClientRecordableCriteria(criteria) and criteria.type == CRITERIA_TYPE.EMOTE and criteria.asset and criteria.asset ~= 0 and Resolvers.GetSingleTargetCreatureModifierAsset(criteria.modifierTree) then
			local emote = emotes[criteria.asset];
			local targetName = Resolvers.NormalizeCriteriaText(Resolvers.GetClientLocaleText("criteriaTrees", criteriaTreeID, "description"));
			if emote and emote.name and emote.name ~= "" and targetName then
				local emoteName = string.upper(emote.name);
				cache[emoteName] = cache[emoteName] or {};
				cache[emoteName][targetName] = cache[emoteName][targetName] or {};
				cache[emoteName][targetName][criteria.id] = criteria;
			end
		end
	end

	Resolvers.emoteTargetCriteriaByName = cache;
	return cache;
end

local function GetEmoteTargetUnit(emoteTarget)
	if type(emoteTarget) == "string" and emoteTarget ~= "" and UnitExists(emoteTarget) then
		return emoteTarget;
	end
	return "target";
end

local function BuildEmoteTargetContext(emoteTarget)
	local unit = GetEmoteTargetUnit(emoteTarget);
	local explicitTargetName = type(emoteTarget) == "string" and emoteTarget ~= "" and not UnitExists(emoteTarget) and emoteTarget or nil;
	local ctx = {
		emoteTargetName = explicitTargetName,
		mapID = GetCurrentMapID(),
		zoneAreaID = GetCurrentZoneAreaID(),
		sourceRaceID = GetPlayerRaceID(),
	};
	if not UnitExists(unit) then
		return ctx;
	end
	ctx.targetUnit = unit;
	local targetName, destGUID = UnitName(unit), UnitGUID(unit);
	ctx.targetName = not Private.IsSecret(targetName) and targetName or nil;
	ctx.destGUID = not Private.IsSecret(destGUID) and destGUID or nil;
	ctx.creatureID = GetCreatureIDFromGUID(ctx.destGUID);
	local targetFacts = ctx.destGUID and Resolvers.CacheTargetFacts(ctx.destGUID, unit, nil, ctx.creatureID) or nil;
	ctx.targetFacts = targetFacts;
	local creature = ctx.creatureID and Resolvers.creatures and Resolvers.creatures[ctx.creatureID] or nil;
	ctx.creatureTypeID = (targetFacts and targetFacts.creatureTypeID) or (creature and creature.type) or nil;
	ctx.creatureClassification = (targetFacts and targetFacts.creatureClassification) or (creature and creature.classification) or nil;
	ctx.targetRaceID = targetFacts and targetFacts.raceID or nil;
	ctx.targetClassID = targetFacts and targetFacts.classID or nil;
	ctx.targetLevel = targetFacts and targetFacts.level or nil;
	ctx.targetSex = targetFacts and targetFacts.sex or nil;
	ctx.targetIsMounted = targetFacts and targetFacts.isMounted or nil;
	if UnitIsPlayer(unit) then
		ctx.targetIsPlayer = true;
		if not ctx.targetRaceID and GetTargetRaceID then
			ctx.targetRaceID = GetTargetRaceID(unit);
		end
	end
	ctx.targetIsDead = UnitIsDeadOrGhost(unit) == true;
	ctx.targetIsEnemy = UnitCanAttack("player", unit) == true;
	return ctx;
end

local function EmoteTargetNameMatchesCriteria(emoteName, criteria, ctx)
	local targetName = ctx and (ctx.emoteTargetName or ctx.targetName);
	local targetKey = Resolvers.NormalizeCriteriaText(targetName);
	if not targetKey then
		return false;
	end
	local criteriaByTarget = Resolvers.GetEmoteTargetCriteriaByName()[emoteName];
	return criteriaByTarget and criteriaByTarget[targetKey] and criteriaByTarget[targetKey][criteria.id] ~= nil;
end

local function RecordEmoteCriteria(emoteToken, emoteTarget)
	if type(emoteToken) ~= "string" then
		return false;
	end

	local emoteName = string.upper(emoteToken);
	local recorded = false;
	local now = GetTime();
	local dedupe = recentEmotes[emoteName] and now - recentEmotes[emoteName] < 0.2;
	if not dedupe then
		recentEmotes[emoteName] = now;
	end

	-- Ungated emote counters.
	local criteriaIDs = GetGenericEmoteCriteriaByName()[emoteName];
	if criteriaIDs and #criteriaIDs > 0 and not dedupe then
		local characterName = GetProgressCharacterName();
		for _, criteriaID in ipairs(criteriaIDs) do
			Resolvers.IncrementCriteriaProgress(criteriaID, 1, nil, characterName);
		end
		recorded = true;
	end

	-- Gated criteria require modifier-tree evaluation against current target.
	local gatedCriteria = GetGatedEmoteCriteriaByName()[emoteName];
	if gatedCriteria and #gatedCriteria > 0 then
		local ctx = BuildEmoteTargetContext(emoteTarget);
		for _, criteria in ipairs(gatedCriteria) do
			if Resolvers.CriteriaAttemptActive(criteria) and (EvaluateCriteriaModifier(criteria, ctx) or EmoteTargetNameMatchesCriteria(emoteName, criteria, ctx)) then
				Resolvers.IncrementCriteriaProgress(criteria.id, 1, nil, GetProgressCharacterName());
				recorded = true;
			end
		end
	end

	if recorded and Achievements.RefreshCriteriaAchievements then
		Achievements.RefreshCriteriaAchievements(true);
	end
	return recorded;
end

Resolvers.RecordEmoteCriteria = RecordEmoteCriteria;

local function HookEmoteCriteria()
	if emoteHooksInstalled then
		return emoteHooksInstalled;
	end

	emoteHooksInstalled = true;
	Resolvers.HookGlobalFunction("DoEmote", function(emoteToken, emoteTarget)
		RecordEmoteCriteria(emoteToken, emoteTarget);
	end);
	return true;
end

-- 37: Hotter Streak requires the current rating in the bracket that was played.
MODIFIER_LEAF_DECODERS[37] = function(ctx, asset)
	local rating = ctx.arenaRating;
	return not Private.IsSecret(rating) and type(rating) == "number" and rating >= (asset or 0);
end;

-- 38: PLAYER_HAS_TITLE. Title APIs differ between Classic branches, so use
-- the direct title-id API when present and fall back to the current title.
MODIFIER_LEAF_DECODERS[38] = function(_, asset)
	return Resolvers.PlayerHasTitle(asset);
end;

-- 39: SOURCE_LEVEL_MIN.
MODIFIER_LEAF_DECODERS[39] = function(_, asset)
	local level = UnitLevel("player");
	return not Private.IsSecret(level) and type(level) == "number" and level >= (asset or 0);
end;

local function ResolveEmote(context)
	return ResolveSavedProgress(context);
end

local function ResolveCriteriaLeaf(context)
	local criteria = context.criteria;
	if not criteria then
		local missingCriteriaID = context.criteriaTree and context.criteriaTree.criteriaID or nil;
		if missingCriteriaID and missingCriteriaID ~= 0 then
			DebugDataInvariant("missing-criteria:" .. tostring(missingCriteriaID), "criteria tree " .. tostring(context.criteriaTreeID) .. " references missing criteria " .. tostring(missingCriteriaID) .. FormatDebugContext(context));
		end
		return BuildResult(false, 0, context.requiredQuantity or GetRequiredQuantity(context.criteriaTree), nil, "missing-criteria");
	end
	if bit.band(criteria.flags or 0, CRITERIA_FLAGS.SERVER_ONLY) == CRITERIA_FLAGS.SERVER_ONLY then
		return ResolveSavedProgress(context);
	end
	local startEvent = criteria.startEvent;
	if startEvent and startEvent ~= CRITERIA_START_EVENT.NONE and not Resolvers.CriteriaAttemptActive(criteria) then
		return BuildResult(false, 0, context.requiredQuantity or GetRequiredQuantity(context.criteriaTree), nil, "criteria-not-started");
	end

	local handler = criteriaTypeHandlers[criteria.type];
	if handler then
		return handler(context);
	end

	return ResolveSavedProgress(context);
end

local function BuildChildContext(context, criteriaTreeID)
	local criteriaTree = CRITERIA_TREE_DATA[criteriaTreeID];
	local criteria = criteriaTree and CRITERIA_DATA[criteriaTree.criteriaID] or nil;
	if criteriaTreeID and criteriaTreeID ~= 0 and not criteriaTree then
		DebugDataInvariant("missing-criteria-tree:" .. tostring(criteriaTreeID), "missing criteria tree " .. tostring(criteriaTreeID) .. FormatDebugContext(context));
	elseif criteriaTree and criteriaTree.criteriaID and criteriaTree.criteriaID ~= 0 and not criteria then
		DebugDataInvariant("missing-criteria:" .. tostring(criteriaTree.criteriaID), "criteria tree " .. tostring(criteriaTreeID) .. " references missing criteria " .. tostring(criteriaTree.criteriaID) .. FormatDebugContext(context));
	end
	return {
		achievementID = context.achievementID,
		achievement = context.achievement,
		criteriaTreeID = criteriaTreeID,
		criteriaTree = criteriaTree,
		criteria = criteria,
		requiredQuantity = GetRequiredQuantity(criteriaTree),
	};
end

local ResolveCriteriaTree;

local function ResolveChildCriteriaTree(context, criteriaTreeID)
	return ResolveCriteriaTree(BuildChildContext(context, criteriaTreeID));
end

local function GetRequiredChildCount(context, childCount, defaultToAll)
	local requiredQuantity = context.criteriaTree and context.criteriaTree.amount or 0;
	if requiredQuantity <= 0 then
		requiredQuantity = defaultToAll and childCount or 1;
	end

	local minimumCriteria = context.achievement and context.achievement.minimumCriteria or 0;
	if minimumCriteria > 0 and minimumCriteria < requiredQuantity then
		requiredQuantity = minimumCriteria;
	end

	return requiredQuantity;
end

local function ResolveCompletedChildCount(context, requireAllChildren, source)
	local childIDs = CRITERIA_TREE_CHILDREN[context.criteriaTreeID];
	local eligibleChildren, completedChildren = 0, 0;
	if childIDs then
		for index = 1, #childIDs do
			local childResult = ResolveChildCriteriaTree(context, childIDs[index]);
			if childResult and childResult.eligible ~= false then
				eligibleChildren = eligibleChildren + 1;
				if childResult.completed then
					completedChildren = completedChildren + 1;
				end
			end
		end
	end
	if eligibleChildren == 0 then
		return ResolveCriteriaLeaf(context);
	end

	local requiredQuantity = requireAllChildren and eligibleChildren or GetRequiredChildCount(context, eligibleChildren, false);
	return BuildResult(completedChildren >= requiredQuantity, completedChildren, requiredQuantity, nil, source or "criteria-children");
end

local function ResolveSingle(context)
	local childIDs = CRITERIA_TREE_CHILDREN[context.criteriaTreeID];
	if childIDs and #childIDs > 0 then
		for _, childID in ipairs(childIDs) do
			local childResult = ResolveChildCriteriaTree(context, childID);
			if childResult and childResult.eligible ~= false then
				return childResult;
			end
		end
	end

	return ResolveCriteriaLeaf(context);
end

local function ResolveSingleNotCompleted(context)
	local result = ResolveSingle(context);
	if not result then
		return nil;
	end

	local completed = result.completed ~= true;
	local quantity = completed and (result.requiredQuantity or 1) or 0;
	return BuildResult(completed, quantity, result.requiredQuantity or 1, result.characterName, "single-not-completed");
end

local function ResolveAnyChild(context)
	local childIDs = CRITERIA_TREE_CHILDREN[context.criteriaTreeID];
	local eligibleChildren, completedChildren = 0, 0;
	local characterName;
	if childIDs then
		for index = 1, #childIDs do
			local childResult = ResolveChildCriteriaTree(context, childIDs[index]);
			if childResult and childResult.eligible ~= false then
				eligibleChildren = eligibleChildren + 1;
				if childResult.completed then
					completedChildren = completedChildren + 1;
					characterName = childResult.characterName or characterName;
				end
			end
		end
	end
	if eligibleChildren == 0 then
		return ResolveCriteriaLeaf(context);
	end

	local requiredQuantity = GetRequiredChildCount(context, eligibleChildren, false);
	return BuildResult(completedChildren >= requiredQuantity, completedChildren, requiredQuantity, characterName, "any-child");
end

local function ResolveSumChildren(context)
	local childIDs = CRITERIA_TREE_CHILDREN[context.criteriaTreeID];
	local eligibleChildren = 0;
	local quantity = 0;
	local summedRequiredQuantity = 0;
	if childIDs then
		for index = 1, #childIDs do
			local childResult = ResolveChildCriteriaTree(context, childIDs[index]);
			if childResult and childResult.eligible ~= false then
				eligibleChildren = eligibleChildren + 1;
				quantity = quantity + (childResult.rawQuantity or childResult.quantity or 0);
				summedRequiredQuantity = summedRequiredQuantity + (childResult.requiredQuantity or 0);
			end
		end
	end
	if eligibleChildren == 0 then
		return ResolveCriteriaLeaf(context);
	end

	local requiredQuantity = context.criteriaTree and context.criteriaTree.amount or 0;
	if requiredQuantity <= 0 then
		requiredQuantity = summedRequiredQuantity;
	end
	if requiredQuantity <= 0 then
		requiredQuantity = eligibleChildren;
	end

	return BuildResult(quantity >= requiredQuantity, quantity, requiredQuantity, nil, "sum-children");
end

local function ResolveMaxChild(context)
	local childIDs = CRITERIA_TREE_CHILDREN[context.criteriaTreeID];
	local eligibleChildren = 0;
	local quantity = 0;
	local largestRequiredQuantity = 0;
	local statLabel;
	if childIDs then
		for index = 1, #childIDs do
			local childID = childIDs[index];
			local childResult = ResolveChildCriteriaTree(context, childID);
			if childResult and childResult.eligible ~= false then
				eligibleChildren = eligibleChildren + 1;
				local childQuantity = childResult.rawQuantity or childResult.quantity or 0;
				if childQuantity > quantity then
					quantity = childQuantity;
					local childTree = CRITERIA_TREE_DATA[childID];
					statLabel = childResult.statLabel or (childTree and childTree.description);
					if statLabel == "" then
						statLabel = nil;
					end
				end
				largestRequiredQuantity = math.max(largestRequiredQuantity, childResult.requiredQuantity or 0);
			end
		end
	end
	if eligibleChildren == 0 then
		return ResolveCriteriaLeaf(context);
	end

	local requiredQuantity = context.criteriaTree and context.criteriaTree.amount or 0;
	if requiredQuantity <= 0 then
		requiredQuantity = largestRequiredQuantity;
	end
	if requiredQuantity <= 0 then
		requiredQuantity = 1;
	end

	return BuildResult(quantity >= requiredQuantity, quantity, requiredQuantity, nil, "max-child", nil, statLabel);
end

local function ResolveSumChildrenWeight(context)
	local childIDs = CRITERIA_TREE_CHILDREN[context.criteriaTreeID];
	local eligibleChildren = 0;
	local quantity = 0;
	local totalWeight = 0;
	if childIDs then
		for index = 1, #childIDs do
			local childID = childIDs[index];
			local childResult = ResolveChildCriteriaTree(context, childID);
			if childResult and childResult.eligible ~= false then
				eligibleChildren = eligibleChildren + 1;
				local childTree = CRITERIA_TREE_DATA[childID];
				local weight = childTree and childTree.amount or 0;
				if weight <= 0 then
					weight = 1;
				end
				totalWeight = totalWeight + weight;
				if childResult.completed then
					quantity = quantity + weight;
				end
			end
		end
	end
	if eligibleChildren == 0 then
		return ResolveCriteriaLeaf(context);
	end

	local requiredQuantity = context.criteriaTree and context.criteriaTree.amount or 0;
	if requiredQuantity <= 0 then
		requiredQuantity = totalWeight;
	end

	return BuildResult(quantity >= requiredQuantity, quantity, requiredQuantity, nil, "sum-children-weight");
end

ResolveCriteriaTree = function(context)
	local criteriaTree = context.criteriaTree;
	if not criteriaTree then
		if context.criteriaTreeID and context.criteriaTreeID ~= 0 then
			DebugDataInvariant("missing-criteria-tree:" .. tostring(context.criteriaTreeID), "missing criteria tree " .. tostring(context.criteriaTreeID) .. FormatDebugContext(context));
		end
		return nil;
	end
	if not CriteriaTreeAppliesToPlayer(criteriaTree) then
		return BuildResult(false, 0, GetRequiredQuantity(criteriaTree), nil, "criteria-tree-faction", false);
	end

	local childIDs = CRITERIA_TREE_CHILDREN[context.criteriaTreeID];
	if criteriaTree.criteriaID and criteriaTree.criteriaID ~= 0 and (not childIDs or #childIDs == 0) then
		return ResolveCriteriaLeaf(context);
	end

	local handler = criteriaTreeOperatorHandlers[criteriaTree.operator or CRITERIA_TREE_OPERATOR.SINGLE];
	if handler then
		return handler(context);
	end

	return ResolveSingle(context);
end

function Resolvers.ResolveCriteriaTree(criteriaTreeID, achievementID)
	local achievement = achievementID and ACHIEVEMENT_DATA[achievementID] or nil;
	return ResolveCriteriaTree(BuildChildContext({ achievementID = achievementID, achievement = achievement }, criteriaTreeID));
end

function Resolvers.SetCriteriaTypeHandler(criteriaType, handler)
	criteriaTypeHandlers[criteriaType] = handler;
end

function Resolvers.SetCriteriaTreeOperatorHandler(operator, handler)
	criteriaTreeOperatorHandlers[operator] = handler;
end

function Resolvers.RegisterQuestAreaQuests(areaID, questIDs)
	areaID = tonumber(areaID);
	if not areaID or areaID == 0 or type(questIDs) ~= "table" then
		return false;
	end

	local storedQuestIDs = {};
	for _, questID in ipairs(questIDs) do
		questID = tonumber(questID);
		if questID and questID ~= 0 then
			tinsert(storedQuestIDs, questID);
		end
	end
	questAreaQuests[areaID] = storedQuestIDs;
	Private.MarkCriteriaSourceChanged("quests");
	return true;
end

function Resolvers.RegisterQuestSortQuests(questSortID, questIDs)
	questSortID = tonumber(questSortID);
	if not questSortID or questSortID == 0 or type(questIDs) ~= "table" then
		return false;
	end

	local storedQuestIDs = {};
	for _, questID in ipairs(questIDs) do
		questID = tonumber(questID);
		if questID and questID ~= 0 then
			tinsert(storedQuestIDs, questID);
		end
	end

	questSortQuests[questSortID] = storedQuestIDs;
	Private.MarkCriteriaSourceChanged("quests");
	return true;
end

function Resolvers.SetCriteriaProgress(criteriaID, quantity, completed, characterName)
	criteriaID = tonumber(criteriaID);
	if not criteriaID or criteriaID == 0 or not Resolvers.CriteriaFactionAllowsProgress(criteriaID) then
		return false;
	end

	local progress = {
		quantity = math.max(0, tonumber(quantity) or 0),
		completed = completed == true,
	};
	if Private.SealSavedRecord then
		Private.SealSavedRecord(progress, "criteria", criteriaID, Resolvers.CriteriaUsesAccountProgress(criteriaID), "quantity", "completed");
	end
	Resolvers.GetSavedCriteriaProgress(criteriaID)[criteriaID] = progress;
	return true;
end

function Resolvers.IncrementCriteriaProgress(criteriaID, amount, requiredQuantity, characterName)
	criteriaID = tonumber(criteriaID);
	if not criteriaID or criteriaID == 0 or not Resolvers.CriteriaFactionAllowsProgress(criteriaID) then
		return false;
	end

	amount = tonumber(amount) or 1;
	if amount < 0 and not Resolvers.HasCriteriaFlag(CRITERIA_DATA[criteriaID], CRITERIA_FLAGS.ALLOW_DECREMENT) then
		return false;
	end

	local savedProgress = Resolvers.GetSavedCriteriaProgress(criteriaID);
	local progress = savedProgress[criteriaID] or {};
	local quantity = math.max(0, (progress.quantity or 0) + amount);
	progress.quantity = quantity;
	progress.completed = progress.completed == true or (requiredQuantity and quantity >= requiredQuantity) or false;
	progress.character = nil;
	if Private.SealSavedRecord then
		Private.SealSavedRecord(progress, "criteria", criteriaID, Resolvers.CriteriaUsesAccountProgress(criteriaID), "quantity", "completed");
	end
	savedProgress[criteriaID] = progress;
	return true;
end

function Resolvers.SetCriteriaAssetProgress(criteriaType, assetID, quantity, completed, characterName)
	criteriaType = tonumber(criteriaType);
	assetID = tonumber(assetID);
	if not criteriaType or assetID == nil then
		return false;
	end

	local criteriaAssetProgress = Resolvers.GetSavedCriteriaAssetProgress(criteriaType, assetID);
	criteriaAssetProgress[criteriaType] = criteriaAssetProgress[criteriaType] or {};
	local progress = {
		quantity = math.max(0, tonumber(quantity) or 0),
		completed = completed == true,
	};
	if Private.SealSavedRecord then
		Private.SealSavedRecord(progress, "criteriaAsset", tostring(criteriaType) .. ":" .. tostring(assetID), Resolvers.CriteriaAssetUsesAccountProgress(criteriaType, assetID), "quantity", "completed");
	end
	criteriaAssetProgress[criteriaType][assetID] = progress;
	return true;
end

function Resolvers.IncrementCriteriaAssetProgress(criteriaType, assetID, amount, requiredQuantity, characterName)
	criteriaType = tonumber(criteriaType);
	assetID = tonumber(assetID);
	if not criteriaType or assetID == nil then
		return false;
	end

	amount = tonumber(amount) or 1;
	if amount < 0 and not Resolvers.CriteriaTypeAssetAllowsDecrement(criteriaType, assetID) then
		return false;
	end

	local criteriaAssetProgress = Resolvers.GetSavedCriteriaAssetProgress(criteriaType, assetID);
	criteriaAssetProgress[criteriaType] = criteriaAssetProgress[criteriaType] or {};
	local progress = criteriaAssetProgress[criteriaType][assetID] or {};
	local quantity = math.max(0, (progress.quantity or 0) + amount);
	progress.quantity = quantity;
	progress.completed = progress.completed == true or (requiredQuantity and quantity >= requiredQuantity) or false;
	progress.character = nil;
	if Private.SealSavedRecord then
		Private.SealSavedRecord(progress, "criteriaAsset", tostring(criteriaType) .. ":" .. tostring(assetID), Resolvers.CriteriaAssetUsesAccountProgress(criteriaType, assetID), "quantity", "completed");
	end
	criteriaAssetProgress[criteriaType][assetID] = progress;
	return true;
end

criteriaTypeHandlers[CRITERIA_TYPE.REACH_LEVEL] = ResolvePlayerLevel;
criteriaTypeHandlers[CRITERIA_TYPE.KILL_NPC] = ResolveSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.EARN_ACHIEVEMENT] = ResolveAchievementCompleted;
criteriaTypeHandlers[CRITERIA_TYPE.QUESTS_COMPLETED] = ResolveTotalQuestsCompleted;
criteriaTypeHandlers[CRITERIA_TYPE.QUESTS_COMPLETED_IN_AREA] = ResolveCompletedQuestsInArea;
criteriaTypeHandlers[CRITERIA_TYPE.CURRENCY_GAINED] = Resolvers.ResolveCurrencyGained;
criteriaTypeHandlers[CRITERIA_TYPE.DAMAGE_DEALT] = function(context) return ResolveAssetCounter(context, "damage-dealt"); end;
criteriaTypeHandlers[CRITERIA_TYPE.DAILY_QUESTS_COMPLETED] = ResolveDailyQuestsCompleted;
criteriaTypeHandlers[CRITERIA_TYPE.COMPLETE_ANY_DAILY_QUEST_PER_DAY] = Resolvers.ResolveSimpleSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.COMPLETE_QUEST] = ResolveCompletedQuest;
criteriaTypeHandlers[CRITERIA_TYPE.RUN_INSTANCE_WITH_MAX_PLAYERS] = function(context) return ResolveAssetCounter(context, "run-instance-max-players"); end;
criteriaTypeHandlers[CRITERIA_TYPE.GET_KILLED_BY_CREATURE] = ResolveSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.DIE_TO_PLAYER] = function(context) return ResolveAssetCounter(context, "die-to-player"); end;
criteriaTypeHandlers[CRITERIA_TYPE.MAX_DISTANCE_FALLEN_WITHOUT_DYING] = Resolvers.ResolveSimpleSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.HAVE_SPELL_CAST_ON_YOU] = ResolveSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.CAST_SPELL] = ResolveSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.WORLD_STATE_UI_VALUE_MODIFIED] = ResolveSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.KILL_PLAYER_IN_AREA] = ResolveSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.WIN_ARENA] = function(context) return ResolveAssetCounter(context, "win-arena"); end;
criteriaTypeHandlers[CRITERIA_TYPE.COMPLETE_ANY_CHALLENGE_MODE] = Resolvers.ResolveSimpleSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.PARTICIPATE_IN_ARENA] = function(context) return ResolveAssetCounter(context, "participate-in-arena"); end;
criteriaTypeHandlers[CRITERIA_TYPE.HONORABLE_KILL] = ResolveSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.SKILL_RAISED] = ResolveSkillRaised;
criteriaTypeHandlers[CRITERIA_TYPE.LEARN_OR_KNOW_SPELL] = ResolveKnownSpell;
criteriaTypeHandlers[CRITERIA_TYPE.ACQUIRE_ITEM] = ResolveAcquireItem;
criteriaTypeHandlers[CRITERIA_TYPE.SKILL_STEP] = ResolveSkillStep;
criteriaTypeHandlers[CRITERIA_TYPE.LEARN_SPELL_FROM_SKILL_LINE] = ResolveSpellFromSkillLine;
criteriaTypeHandlers[CRITERIA_TYPE.LEARN_TRADESKILL_SKILL_LINE] = ResolveSpellFromSkillLine;
criteriaTypeHandlers[CRITERIA_TYPE.DEPRECATED_PVP_TITLES] = ResolveReachedPVPRank;
criteriaTypeHandlers[CRITERIA_TYPE.BANK_SLOTS_PURCHASED] = Resolvers.ResolveBankSlotsPurchased;
criteriaTypeHandlers[CRITERIA_TYPE.DIE_ON_MAP] = ResolveDeathsInArea;
criteriaTypeHandlers[CRITERIA_TYPE.DIE_ANYWHERE] = ResolveDieAnywhere;
criteriaTypeHandlers[CRITERIA_TYPE.DIE_IN_INSTANCE_WITH_MAX_PLAYERS] = ResolveDieInInstanceWithMaxPlayers;
criteriaTypeHandlers[CRITERIA_TYPE.PARTICIPATE_IN_BATTLEGROUND] = ResolveParticipateInBattleground;
criteriaTypeHandlers[CRITERIA_TYPE.WIN_BATTLEGROUND] = function(context) return ResolveAssetCounter(context, "win-battleground"); end;
criteriaTypeHandlers[CRITERIA_TYPE.DIE_TO_ENVIRONMENTAL_DAMAGE] = function(context) return ResolveAssetCounter(context, "die-to-environmental-damage"); end;
criteriaTypeHandlers[CRITERIA_TYPE.WIN_DUEL] = function(context) return ResolveAssetCounter(context, "win-duel"); end;
criteriaTypeHandlers[CRITERIA_TYPE.LOSE_DUEL] = function(context) return ResolveAssetCounter(context, "lose-duel"); end;
criteriaTypeHandlers[CRITERIA_TYPE.USE_ITEM] = ResolveUseItem;
criteriaTypeHandlers[CRITERIA_TYPE.LOOT_ITEM] = ResolveSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.REVEAL_WORLD_MAP_OVERLAY] = ResolveRevealedWorldMapOverlay;
criteriaTypeHandlers[CRITERIA_TYPE.GOT_HAIRCUT] = function(context) return ResolveAssetCounter(context, "got-haircut"); end;
criteriaTypeHandlers[CRITERIA_TYPE.NEED_ROLL] = Resolvers.ResolveSimpleSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.GREED_ROLL] = Resolvers.ResolveSimpleSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.HEALING_DONE] = function(context) return ResolveAssetCounter(context, "healing-done"); end;
criteriaTypeHandlers[CRITERIA_TYPE.USE_GAME_OBJECT] = Resolvers.ResolveSimpleSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.COMPLETE_CHALLENGE_MODE_ON_MAP] = Resolvers.ResolveSimpleSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.GAIN_AURA] = Resolvers.ResolveGainAura;
criteriaTypeHandlers[CRITERIA_TYPE.CATCH_FISH_IN_POOL] = Resolvers.ResolveSimpleSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.PLAYER_TRIGGER_GAME_EVENT] = Resolvers.ResolveSimpleSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.LOGIN] = Resolvers.ResolveSimpleSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.KILLING_BLOW_TO_CLASS] = ResolveSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.KILLING_BLOW_TO_RACE] = ResolveSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.KILLING_BLOW] = ResolveSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.KILL_PLAYER_NO_HONOR_CHECK] = ResolveSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.KILL_ANY_NPC] = ResolveSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.WIN_RANKED_ARENA_MATCH] = Resolvers.ResolveSimpleSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.TEAM_ARENA_RATING] = function(context) return Resolvers.ResolveArenaRating(context, false); end;
criteriaTypeHandlers[CRITERIA_TYPE.PERSONAL_ARENA_RATING] = function(context) return Resolvers.ResolveArenaRating(context, true); end;
criteriaTypeHandlers[CRITERIA_TYPE.SELL_ITEMS_TO_VENDORS] = function(context) return ResolveAssetCounter(context, "sell-items-to-vendors"); end;
criteriaTypeHandlers[CRITERIA_TYPE.MONEY_SPENT_ON_RESPECS] = function(context) return ResolveAssetCounter(context, "money-spent-on-respecs"); end;
criteriaTypeHandlers[CRITERIA_TYPE.TOTAL_RESPECS] = function(context) return ResolveAssetCounter(context, "total-respecs"); end;
criteriaTypeHandlers[CRITERIA_TYPE.MONEY_EARNED_FROM_QUESTING] = function(context) return ResolveAssetCounter(context, "money-earned-from-questing"); end;
criteriaTypeHandlers[CRITERIA_TYPE.MONEY_SPENT_ON_TAXIS] = function(context) return ResolveAssetCounter(context, "money-spent-on-taxis"); end;
criteriaTypeHandlers[CRITERIA_TYPE.MONEY_SPENT_AT_BARBER] = function(context) return ResolveAssetCounter(context, "money-spent-at-barber"); end;
criteriaTypeHandlers[CRITERIA_TYPE.MONEY_SPENT_ON_POSTAGE] = function(context) return ResolveAssetCounter(context, "money-spent-on-postage"); end;
criteriaTypeHandlers[CRITERIA_TYPE.MONEY_LOOTED_FROM_CREATURES] = function(context) return ResolveAssetCounter(context, "money-looted-from-creatures"); end;
criteriaTypeHandlers[CRITERIA_TYPE.MONEY_EARNED_FROM_AUCTIONS] = function(context) return ResolveAssetCounter(context, "money-earned-from-auctions"); end;
criteriaTypeHandlers[CRITERIA_TYPE.AUCTION_ITEMS_POSTED] = function(context) return ResolveAssetCounter(context, "auction-items-posted"); end;
criteriaTypeHandlers[CRITERIA_TYPE.HIGHEST_AUCTION_BID] = function(context) return ResolveAssetCounter(context, "highest-auction-bid"); end;
criteriaTypeHandlers[CRITERIA_TYPE.AUCTIONS_WON] = function(context) return ResolveAssetCounter(context, "auctions-won"); end;
criteriaTypeHandlers[CRITERIA_TYPE.HIGHEST_ITEM_SOLD_VALUE] = function(context) return ResolveAssetCounter(context, "highest-item-sold-value"); end;
criteriaTypeHandlers[CRITERIA_TYPE.MOST_MONEY_OWNED] = Resolvers.ResolveMostMoneyOwned;
criteriaTypeHandlers[CRITERIA_TYPE.LOOT_ANY_ITEM] = Resolvers.ResolveSimpleSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.OBTAIN_ANY_ITEM] = Resolvers.ResolveSimpleSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.ROLL_ANY_NEED] = function(context) return ResolveAssetCounter(context, "roll-any-need"); end;
criteriaTypeHandlers[CRITERIA_TYPE.ROLL_ANY_GREED] = function(context) return ResolveAssetCounter(context, "roll-any-greed"); end;
criteriaTypeHandlers[CRITERIA_TYPE.ACCOUNT_KNOWS_PET] = Resolvers.ResolveSimpleSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.DEFEAT_ENCOUNTER_WHILE_ELIGIBLE_FOR_LOOT] = Resolvers.ResolveSimpleSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.HIGHEST_DAMAGE_IN_SINGLE_ABILITY] = function(context) return ResolveAssetCounter(context, "highest-damage-single-ability"); end;
criteriaTypeHandlers[CRITERIA_TYPE.MOST_DAMAGE_TAKEN_IN_SINGLE_HIT] = function(context) return ResolveAssetCounter(context, "most-damage-taken-single-hit"); end;
criteriaTypeHandlers[CRITERIA_TYPE.TOTAL_DAMAGE_TAKEN] = function(context) return ResolveAssetCounter(context, "total-damage-taken"); end;
criteriaTypeHandlers[CRITERIA_TYPE.LARGEST_HEAL_CAST] = function(context) return ResolveAssetCounter(context, "largest-heal-cast"); end;
criteriaTypeHandlers[CRITERIA_TYPE.TOTAL_HEALING_RECEIVED] = function(context) return ResolveAssetCounter(context, "total-healing-received"); end;
criteriaTypeHandlers[CRITERIA_TYPE.LARGEST_HEAL_RECEIVED] = function(context) return ResolveAssetCounter(context, "largest-heal-received"); end;
criteriaTypeHandlers[CRITERIA_TYPE.ABANDON_ANY_QUEST] = function(context) return ResolveAssetCounter(context, "abandon-any-quest"); end;
criteriaTypeHandlers[CRITERIA_TYPE.BUY_TAXI] = function(context) return ResolveAssetCounter(context, "buy-taxi"); end;
criteriaTypeHandlers[CRITERIA_TYPE.GET_LOOT_BY_ACQUISITION] = Resolvers.ResolveSimpleSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.LAND_TARGETED_SPELL] = ResolveSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.HONORABLE_KILLS_LOGIN_COUNTER] = Resolvers.ResolveHonorableKills;
criteriaTypeHandlers[CRITERIA_TYPE.ACCEPT_SUMMON] = function(context) return ResolveAssetCounter(context, "accept-summon"); end;
criteriaTypeHandlers[CRITERIA_TYPE.EARN_ACHIEVEMENT_POINTS] = Resolvers.ResolveAchievementPoints;
criteriaTypeHandlers[CRITERIA_TYPE.DISENCHANT_ROLL] = Resolvers.ResolveSimpleSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.ROLL_ANY_DISENCHANT] = function(context) return ResolveAssetCounter(context, "roll-any-disenchant"); end;
criteriaTypeHandlers[CRITERIA_TYPE.COMPLETE_LFG_DUNGEON] = Resolvers.ResolveSimpleSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.COMPLETE_LFG_DUNGEON_WITH_STRANGERS] = Resolvers.ResolveSimpleSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.DEFEAT_ENCOUNTER] = Resolvers.ResolveSimpleSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.REPUTATION_GAINED] = ResolveReputationGained;
criteriaTypeHandlers[CRITERIA_TYPE.TOTAL_EXALTED_FACTIONS] = ResolveTotalExaltedFactions;
criteriaTypeHandlers[CRITERIA_TYPE.EQUIP_ITEM] = ResolveEquipItem;
criteriaTypeHandlers[CRITERIA_TYPE.EQUIP_ITEM_IN_SLOT] = ResolveEquipItemInSlot;
criteriaTypeHandlers[CRITERIA_TYPE.QUESTS_COMPLETED_IN_SORT] = ResolveCompletedQuestsInSort;
criteriaTypeHandlers[CRITERIA_TYPE.EMOTE] = ResolveEmote;
criteriaTypeHandlers[CRITERIA_TYPE.TOTAL_REVERED_FACTIONS] = ResolveTotalReveredFactions;
criteriaTypeHandlers[CRITERIA_TYPE.TOTAL_HONORED_FACTIONS] = ResolveTotalHonoredFactions;
criteriaTypeHandlers[CRITERIA_TYPE.TOTAL_FACTIONS_ENCOUNTERED] = ResolveTotalFactionsEncountered;
criteriaTypeHandlers[CRITERIA_TYPE.EARN_LICENSE] = Resolvers.ResolveSimpleSavedProgress;
criteriaTypeHandlers[CRITERIA_TYPE.TRACKING_QUEST_COMPLETED] = ResolveCompletedQuest;

-- The cross-pass cache trusts a type only while its handler is still the snapshot taken here.
function Resolvers.SnapshotSavedOnlyCriteriaTypeHandlers()
	local savedOnlyFunctions = {
		[ResolveSavedProgress] = true,
		[Resolvers.ResolveSimpleSavedProgress] = true,
		[ResolveUseItem] = true,
		[ResolveEmote] = true,
		[ResolveDeathsInArea] = true,
		[ResolveDieAnywhere] = true,
		[ResolveDieInInstanceWithMaxPlayers] = true,
		[ResolveParticipateInBattleground] = true,
	};
	local handlers = {};
	for criteriaType, handler in pairs(criteriaTypeHandlers) do
		if savedOnlyFunctions[handler] then
			handlers[criteriaType] = handler;
		end
	end
	for _, name in ipairs({ "DAMAGE_DEALT", "RUN_INSTANCE_WITH_MAX_PLAYERS", "DIE_TO_PLAYER", "WIN_ARENA", "PARTICIPATE_IN_ARENA", "WIN_BATTLEGROUND", "DIE_TO_ENVIRONMENTAL_DAMAGE", "WIN_DUEL", "LOSE_DUEL", "GOT_HAIRCUT", "HEALING_DONE", "SELL_ITEMS_TO_VENDORS", "MONEY_SPENT_ON_RESPECS", "TOTAL_RESPECS", "MONEY_EARNED_FROM_QUESTING", "MONEY_SPENT_ON_TAXIS", "MONEY_SPENT_AT_BARBER", "MONEY_SPENT_ON_POSTAGE", "MONEY_LOOTED_FROM_CREATURES", "MONEY_EARNED_FROM_AUCTIONS", "AUCTION_ITEMS_POSTED", "HIGHEST_AUCTION_BID", "AUCTIONS_WON", "HIGHEST_ITEM_SOLD_VALUE", "ROLL_ANY_NEED", "ROLL_ANY_GREED", "HIGHEST_DAMAGE_IN_SINGLE_ABILITY", "MOST_DAMAGE_TAKEN_IN_SINGLE_HIT", "TOTAL_DAMAGE_TAKEN", "LARGEST_HEAL_CAST", "TOTAL_HEALING_RECEIVED", "LARGEST_HEAL_RECEIVED", "ABANDON_ANY_QUEST", "BUY_TAXI", "ACCEPT_SUMMON", "ROLL_ANY_DISENCHANT" }) do
		local criteriaType = CRITERIA_TYPE[name];
		if criteriaType and criteriaTypeHandlers[criteriaType] then
			handlers[criteriaType] = criteriaTypeHandlers[criteriaType];
		end
	end
	Resolvers.savedOnlyCriteriaTypeHandlers = handlers;
end
Resolvers.SnapshotSavedOnlyCriteriaTypeHandlers();

-- These read client state only through the scan caches; a read past a cache sets evaluationVolatile.
function Resolvers.SnapshotCacheBackedCriteriaTypeHandlers()
	local sources = {
		ACQUIRE_ITEM = { "items" },
		EQUIP_ITEM = { "items" },
		LEARN_OR_KNOW_SPELL = { "spells" },
		LEARN_SPELL_FROM_SKILL_LINE = { "spells", "items" },
		LEARN_TRADESKILL_SKILL_LINE = { "spells", "items" },
		SKILL_RAISED = { "skills" },
		SKILL_STEP = { "skills", "spells" },
		TOTAL_EXALTED_FACTIONS = { "factions" },
		TOTAL_REVERED_FACTIONS = { "factions" },
		TOTAL_HONORED_FACTIONS = { "factions" },
		TOTAL_FACTIONS_ENCOUNTERED = { "factions" },
		REVEAL_WORLD_MAP_OVERLAY = { "exploration" },
		COMPLETE_QUEST = { "quests" },
		TRACKING_QUEST_COMPLETED = { "quests" },
		QUESTS_COMPLETED = { "quests" },
		QUESTS_COMPLETED_IN_AREA = { "quests" },
		QUESTS_COMPLETED_IN_SORT = { "quests" },
	};
	local handlers = {};
	for name, list in pairs(sources) do
		local criteriaType = CRITERIA_TYPE[name];
		if criteriaType and criteriaTypeHandlers[criteriaType] then
			handlers[criteriaType] = { handler = criteriaTypeHandlers[criteriaType], sources = list };
		end
	end
	Resolvers.cacheBackedCriteriaTypeHandlers = handlers;
end
Resolvers.SnapshotCacheBackedCriteriaTypeHandlers();

criteriaTreeOperatorHandlers[CRITERIA_TREE_OPERATOR.SINGLE] = ResolveSingle;
criteriaTreeOperatorHandlers[CRITERIA_TREE_OPERATOR.SINGLE_NOT_COMPLETED] = ResolveSingleNotCompleted;
criteriaTreeOperatorHandlers[CRITERIA_TREE_OPERATOR.ALL] = function(context)
	return ResolveCompletedChildCount(context, true, "all-children");
end;
criteriaTreeOperatorHandlers[CRITERIA_TREE_OPERATOR.SUM_CHILDREN] = ResolveSumChildren;
criteriaTreeOperatorHandlers[CRITERIA_TREE_OPERATOR.MAX_CHILD] = ResolveMaxChild;
criteriaTreeOperatorHandlers[CRITERIA_TREE_OPERATOR.COUNT_DIRECT_CHILDREN] = function(context)
	return ResolveCompletedChildCount(context, false, "count-direct-children");
end;
criteriaTreeOperatorHandlers[CRITERIA_TREE_OPERATOR.ANY] = ResolveAnyChild;
criteriaTreeOperatorHandlers[CRITERIA_TREE_OPERATOR.SUM_CHILDREN_WEIGHT] = ResolveSumChildrenWeight;
function Resolvers.SnapshotCriteriaTreeOperatorHandlers()
	local operators = {};
	for operator, handler in pairs(criteriaTreeOperatorHandlers) do
		operators[operator] = handler;
	end
	Resolvers.originalCriteriaTreeOperatorHandlers = operators;
	Resolvers.originalResolveCriteriaTree = Resolvers.ResolveCriteriaTree;
	Resolvers.originalResolveSpecialAchievementState = Resolvers.ResolveSpecialAchievementState;
end
Resolvers.SnapshotCriteriaTreeOperatorHandlers();

Achievements.ResolveCriteriaTree = Resolvers.ResolveCriteriaTree;
Achievements.RegisterQuestAreaQuests = Resolvers.RegisterQuestAreaQuests;
Achievements.RegisterQuestSortQuests = Resolvers.RegisterQuestSortQuests;
Achievements.HandleCombatLogCriteria = HandleCombatLogCriteria;
Achievements.RecordHonorGainCriteria = Resolvers.RecordHonorGainCriteria;
Resolvers.RecordCombatCriteriaAsset = RecordCombatCriteriaAsset;
Resolvers.BuildKillCombatContext = BuildKillCombatContext;
Resolvers.GetCreatureIDFromGUID = GetCreatureIDFromGUID;
Resolvers.GetProgressCharacterName = GetProgressCharacterName;
Achievements.RecordUsedItem = RecordUsedItemID;
Achievements.RecordPlayerDeath = RecordPlayerDeath;
Achievements.RecordBattlegroundParticipation = RecordBattlegroundParticipation;
Achievements.RecordBattlegroundWin = RecordBattlegroundWin;
Achievements.RecordBattlefieldObjectives = Resolvers.RecordBattlefieldObjectives;
Achievements.RequestBattlefieldObjectiveScore = Resolvers.RequestBattlefieldObjectiveScore;
Achievements.RecordArenaParticipation = Resolvers.RecordArenaParticipation;
Achievements.RecordArenaWin = Resolvers.RecordArenaWin;
Achievements.RecordLoginCriteria = Resolvers.RecordLoginCriteria;
Achievements.RecordCurrencyScan = Resolvers.RecordCurrencyScan;
Achievements.RecordPlayerSpellcast = Resolvers.RecordPlayerSpellcast;
Achievements.RecordLootAcquisitionCriteria = Resolvers.RecordLootAcquisitionCriteria;
Achievements.RecordLootWindowCriteria = Resolvers.RecordLootWindowCriteria;
Achievements.RecordMoneyChatCriteria = Resolvers.RecordMoneyChatCriteria;
Achievements.RecordMailboxAuctionCriteria = Resolvers.RecordMailboxAuctionCriteria;
Achievements.RecordGameObjectTextCriteria = Resolvers.RecordGameObjectTextCriteria;
Achievements.RecordInstanceRun = Resolvers.RecordInstanceRun;
Achievements.RecordEncounterDefeat = Resolvers.RecordEncounterDefeat;
Achievements.RecordPlayerMoneySnapshot = Resolvers.RecordPlayerMoneySnapshot;
Achievements.RecordBarberShopCriteria = Resolvers.RecordBarberShopCriteria;
Achievements.BackfillCurrentState = Resolvers.BackfillCurrentState;
Achievements.BackfillLootedItems = Resolvers.BackfillLootedItems;
Achievements.ScheduleLootedItemBackfill = Resolvers.ScheduleLootedItemBackfill;
Achievements.BackfillBankLootedItems = Resolvers.BackfillBankLootedItems;
Achievements.hookSimpleActionCriteria = Resolvers.HookSimpleActionCriteria;
Achievements.RecordDuelOutcomeFromSystemMessage = Resolvers.RecordDuelOutcomeFromSystemMessage;
Achievements.RecordDuelRequested = Resolvers.RecordDuelRequested;
Achievements.RecordDuelFinished = Resolvers.RecordDuelFinished;
Achievements.RecordCriteriaStart = Resolvers.RecordCriteriaStart;
Achievements.RecordCriteriaFail = Resolvers.RecordCriteriaFail;
if Resolvers.DebugEvaluateAllAchievements then
	Achievements.DebugEvaluateAllAchievements = Resolvers.DebugEvaluateAllAchievements;
end
Achievements.RecordQuestAccepted = Resolvers.RecordQuestAccepted;
Achievements.RecordQuestTurnedIn = Resolvers.RecordQuestTurnedIn;
Achievements.RecordDailyQuestResetCheck = Resolvers.RecordDailyQuestResetCheck;
Achievements.RecordPlayerAuraCriteria = Resolvers.RecordPlayerAuraCriteria;
Achievements.RecordDualTalentSpecializationCriteria = Resolvers.RecordDualTalentSpecializationCriteria;
Achievements.hookItemUseCriteria = HookItemUseCriteria;
Achievements.RecordEmoteCriteria = RecordEmoteCriteria;
Achievements.hookEmoteCriteria = HookEmoteCriteria;
Achievements.RecordEquippedItemSlot = Resolvers.RecordEquippedItemSlot;
Achievements.RecordWorldStateScan = Resolvers.RecordWorldStateScan;
Achievements.HasActiveWorldStateContext = Resolvers.HasActiveWorldStateContext;
Achievements.RecordBattlegroundWorldStateMessage = Resolvers.RecordBattlegroundWorldStateMessage;
Achievements.RecordLFGState = Resolvers.RecordLFGState;
Achievements.ClearQuestCompletionCache = ClearCompletedQuestLookup;
Achievements.ClearExplorationCache = ClearExploredWorldMapOverlayCache;
Achievements.UpdateExplorationForCurrentMap = Resolvers.UpdateExploredWorldMapOverlaysForCurrentMap;
Achievements.ClearCharacterScanCache = ClearCharacterScanCache;
Achievements.CountCompletedQuestsInArea = CountCompletedQuestsInArea;
Achievements.CountCompletedQuestsInSort = CountCompletedQuestsInSort;
Achievements.SetCriteriaProgress = Resolvers.SetCriteriaProgress;
Achievements.IncrementCriteriaProgress = Resolvers.IncrementCriteriaProgress;
Achievements.SetCriteriaAssetProgress = Resolvers.SetCriteriaAssetProgress;
Achievements.IncrementCriteriaAssetProgress = Resolvers.IncrementCriteriaAssetProgress;
