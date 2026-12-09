local Achievements = _G.Achievements;
if not Achievements then
	error("Achievements: Achievements.lua must load before AchievementsCriteria.lua");
end

local Private = Achievements.private;
local GetCoinTextureString = GetCoinTextureString or (rawget(_G, "AchievementsForeverCompat") or {}).GetCoinTextureString;
local data = Private.data;
local ACHIEVEMENT_DATA = data.achievements;
local CRITERIA_DATA = data.criteria;
local CRITERIA_TREE_DATA = data.criteriaTrees;
local CRITERIA_TREE_CHILDREN = data.criteriaTreeChildren;
local CRITERIA_BY_ACHIEVEMENT = data.criteriaByAchievement;
local ACHIEVEMENT_BY_CRITERIA = data.achievementByCriteria;

local CRITERIA_TYPE_REACH_LEVEL = Achievements.criteriaResolvers.criteriaTypes.REACH_LEVEL;
local CRITERIA_TREE_FLAGS = Achievements.criteriaResolvers.criteriaTreeFlags;
local CRITERIA_TREE_FLAG_DO_NOT_DISPLAY = CRITERIA_TREE_FLAGS.DO_NOT_DISPLAY;
local CRITERIA_TREE_FLAG_IS_DATE = CRITERIA_TREE_FLAGS.IS_DATE;
local CRITERIA_TREE_FLAG_IS_MONEY = CRITERIA_TREE_FLAGS.IS_MONEY;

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

local ACHIEVEMENT_FLAGS = Private.ACHIEVEMENT_FLAGS or {
	MAX_USED = 0x10,
	AVERAGE = 0x40,
	PROGRESS_BAR = 0x80,
};

local evaluatingAchievements = {};
local evaluationGuardHits = 0;
local refreshEvaluationMemo;
local MEMO_NIL = {};
local FULL_REFRESH_MIN_INTERVAL = 2;
local FULL_REFRESH_COMBAT_INTERVAL = 4;
local FULL_REFRESH_SAFETY_INTERVAL = 60;
local TYPED_REFRESH_MERGE_WINDOW = 0.5;
local fullRefreshTimerPending;
local fullRefreshDueAt;
local typedRefreshTimerPending;
local lastFullRefreshAt;
local pendingCriteriaRefreshFull;
local pendingCriteriaRefreshShowAlerts;
local pendingCriteriaRefreshReasons = {};
local pendingCriteriaRefreshTypes;
local runningScheduledCriteriaRefresh;
local allAchievementIDs;
local achievementCriteriaTypeCache;
local displayableCriteriaIndicesCache = {};
local criteriaTreeFlagCache = {};
local crossPassCache;
local crossPassInfo = {};
local refreshCandidateOwner = {};
local knownCompleteRecords = {};
local knownCompleteStamps = {};

local function GetDebugMilliseconds()
	return debugprofilestop();
end

local function DebugCriteria(message)
	if Private and Private.DebugMessage then
		Private.DebugMessage("criteria: " .. tostring(message));
	end
end

local function IsCriteriaDebugEnabled()
	return Private.IsDebugEnabled ~= nil and Private.IsDebugEnabled() == true;
end

local function AddCriteriaRefreshReason(reason)
	if type(reason) == "string" and reason ~= "" and IsCriteriaDebugEnabled() then
		pendingCriteriaRefreshReasons[#pendingCriteriaRefreshReasons + 1] = reason;
	end
end

local function TakeCriteriaRefreshReasons()
	local reasons = table.concat(pendingCriteriaRefreshReasons, ",");
	pendingCriteriaRefreshReasons = {};
	return reasons;
end

local function HasCriteriaTreeFlag(criteriaTree, flag)
	local flags = criteriaTree and criteriaTree.flags or 0;
	return bit.band(flags, flag) == flag;
end

local function HasAchievementFlag(achievement, flag)
	local flags = achievement and achievement.flags or 0;
	return bit.band(flags, flag) == flag;
end

local function AddFlag(flags, flag)
	flags = flags or 0;
	if bit.band(flags, flag) == flag then
		return flags;
	end
	return bit.bor(flags, flag);
end

local function CriteriaTreeHasFlag(criteriaTreeID, flag)
	if not criteriaTreeID then
		return false;
	end

	criteriaTreeFlagCache[flag] = criteriaTreeFlagCache[flag] or {};
	local flagCache = criteriaTreeFlagCache[flag];
	if flagCache[criteriaTreeID] ~= nil then
		return flagCache[criteriaTreeID];
	end

	local criteriaTree = criteriaTreeID and CRITERIA_TREE_DATA[criteriaTreeID];
	if not criteriaTree then
		flagCache[criteriaTreeID] = false;
		return false;
	end
	if HasCriteriaTreeFlag(criteriaTree, flag) then
		flagCache[criteriaTreeID] = true;
		return true;
	end
	for _, childID in ipairs(CRITERIA_TREE_CHILDREN[criteriaTreeID] or {}) do
		if CriteriaTreeHasFlag(childID, flag) then
			flagCache[criteriaTreeID] = true;
			return true;
		end
	end
	flagCache[criteriaTreeID] = false;
	return false;
end

local function FormatStatisticInteger(quantity)
	return tostring(math.floor((tonumber(quantity) or 0) + 0.5));
end

local function FormatStatisticDecimal(quantity)
	local formatted = string.format("%.2f", quantity or 0);
	formatted = string.gsub(formatted, "0+$", "");
	formatted = string.gsub(formatted, "%.$", "");
	if formatted == "-0" then
		return "0";
	end
	return formatted;
end

local function HexEncodeTransport(value)
	return (tostring(value or ""):gsub(".", function(character)
		return string.format("%02X", string.byte(character));
	end));
end

local function HexDecodeTransport(value)
	if type(value) ~= "string" or value == "" then
		return nil;
	end
	return (value:gsub("(%x%x)", function(hex)
		return string.char(tonumber(hex, 16));
	end));
end

local function GetSavedCompletionTimestamp(savedState)
	if Private.GetSavedCompletionTimestamp then
		return Private.GetSavedCompletionTimestamp(savedState);
	end
	return tonumber(savedState and savedState.ts);
end

local function GetStatisticElapsedDays()
	local db = rawget(_G, "AchievementsCharacterDB");
	local timeFunction = rawget(_G, "time");
	if type(db) ~= "table" or type(timeFunction) ~= "function" then
		return nil;
	end

	local now = timeFunction();
	if type(now) ~= "number" or now <= 0 then
		return nil;
	end

	local startedAt = tonumber(db.statisticsStartedAt) or now;
	db.statisticsStartedAt = startedAt;

	if type(db.completed) == "table" then
		for _, savedState in pairs(db.completed) do
			local completedAt = GetSavedCompletionTimestamp(savedState);
			if completedAt and completedAt < startedAt then
				startedAt = completedAt;
			end
		end
	end

	if startedAt > now then
		startedAt = now;
	end
	if startedAt < db.statisticsStartedAt then
		db.statisticsStartedAt = startedAt;
	end

	local days = (now - startedAt) / 86400;
	if days < 1 then
		return 1;
	end
	return days;
end

local function GetDisplayableCriteriaIndices(achievementID)
	if not achievementID then
		return nil;
	end
	if displayableCriteriaIndicesCache[achievementID] ~= nil then
		return displayableCriteriaIndicesCache[achievementID] or nil;
	end

	local criteria = CRITERIA_BY_ACHIEVEMENT[achievementID];
	if not criteria then
		displayableCriteriaIndicesCache[achievementID] = false;
		return nil;
	end

	local result = {};
	for i, criteriaTreeID in ipairs(criteria) do
		local criteriaTree = CRITERIA_TREE_DATA[criteriaTreeID];
		if not criteriaTree or not HasCriteriaTreeFlag(criteriaTree, CRITERIA_TREE_FLAG_DO_NOT_DISPLAY) then
			result[#result + 1] = i;
		end
	end
	displayableCriteriaIndicesCache[achievementID] = result;
	return result;
end

local function GetRequiredQuantity(criteriaTree)
	local requiredQuantity = criteriaTree and criteriaTree.amount or 0;
	if requiredQuantity <= 0 then
		return 1;
	end

	return requiredQuantity;
end

local function GetCriteriaDescription(achievementID, criteriaTree)
	local criteriaString = criteriaTree and criteriaTree.description;
	if criteriaString and criteriaString ~= "" then
		return criteriaString;
	end

	local achievement = ACHIEVEMENT_DATA[achievementID];
	return achievement and achievement.description or "";
end

local function BuildQuantityString(quantity, requiredQuantity, criteriaTree)
	quantity = quantity or 0;
	requiredQuantity = requiredQuantity or 1;

	if HasCriteriaTreeFlag(criteriaTree, CRITERIA_TREE_FLAGS.IS_MONEY) and GetCoinTextureString then
		return GetCoinTextureString(quantity);
	end

	if HasCriteriaTreeFlag(criteriaTree, CRITERIA_TREE_FLAGS.IS_DATE) and quantity > 0 and date then
		return date("%m/%d/%y", quantity);
	end

	return string.format("%d / %d", quantity, requiredQuantity);
end

local function BuildStatisticQuantityString(statistic, quantity, criteriaTreeID, statLabel)
	quantity = tonumber(quantity) or 0;
	if quantity <= 0 then
		return "--";
	end

	if CriteriaTreeHasFlag(criteriaTreeID, CRITERIA_TREE_FLAG_IS_MONEY) and GetCoinTextureString then
		return GetCoinTextureString(quantity);
	end

	local dateFunction = rawget(_G, "date");
	if CriteriaTreeHasFlag(criteriaTreeID, CRITERIA_TREE_FLAG_IS_DATE) and quantity > 0 and dateFunction then
		return dateFunction("%m/%d/%y", quantity);
	end

	if HasAchievementFlag(statistic, ACHIEVEMENT_FLAGS.AVERAGE) then
		local elapsedDays = GetStatisticElapsedDays();
		if not elapsedDays or elapsedDays <= 0 then
			return "--";
		end
		return FormatStatisticDecimal(quantity / elapsedDays);
	end

	if HasAchievementFlag(statistic, ACHIEVEMENT_FLAGS.MAX_USED) and statLabel and statLabel ~= "" then
		return FormatStatisticInteger(quantity) .. " (" .. statLabel .. ")";
	end

	return FormatStatisticInteger(quantity);
end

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

local function GetAllAchievementIDs()
	if allAchievementIDs then
		return allAchievementIDs;
	end
	allAchievementIDs = {};
	for achievementID in pairs(ACHIEVEMENT_DATA) do
		tinsert(allAchievementIDs, achievementID);
	end
	table.sort(allAchievementIDs);
	return allAchievementIDs;
end

local function AddCriteriaTreeTypes(criteriaTreeID, criteriaTypes, seenTrees)
	criteriaTreeID = tonumber(criteriaTreeID);
	if not criteriaTreeID or seenTrees[criteriaTreeID] then
		return;
	end
	seenTrees[criteriaTreeID] = true;

	local criteriaTree = CRITERIA_TREE_DATA[criteriaTreeID];
	local criteria = criteriaTree and CRITERIA_DATA[criteriaTree.criteriaID];
	local criteriaType = criteria and tonumber(criteria.type);
	if criteriaType then
		criteriaTypes[criteriaType] = true;
	end

	for _, childID in ipairs(CRITERIA_TREE_CHILDREN[criteriaTreeID] or {}) do
		AddCriteriaTreeTypes(childID, criteriaTypes, seenTrees);
	end
end

local function AddAchievementCriteriaTypes(achievementID, criteriaTypes)
	local achievement = ACHIEVEMENT_DATA[achievementID];
	local seenTrees = {};
	local rootID = GetAchievementCriteriaRootID(achievement);
	if rootID then
		AddCriteriaTreeTypes(rootID, criteriaTypes, seenTrees);
	end
	for _, criteriaTreeID in ipairs(CRITERIA_BY_ACHIEVEMENT[achievementID] or {}) do
		AddCriteriaTreeTypes(criteriaTreeID, criteriaTypes, seenTrees);
	end
end

local function GetAchievementCriteriaTypeCache()
	if achievementCriteriaTypeCache then
		return achievementCriteriaTypeCache;
	end
	achievementCriteriaTypeCache = {};
	for achievementID in pairs(ACHIEVEMENT_DATA) do
		local criteriaTypes = {};
		AddAchievementCriteriaTypes(achievementID, criteriaTypes);
		for criteriaType in pairs(criteriaTypes) do
			achievementCriteriaTypeCache[criteriaType] = achievementCriteriaTypeCache[criteriaType] or {};
			achievementCriteriaTypeCache[criteriaType][achievementID] = true;
		end
	end
	return achievementCriteriaTypeCache;
end

-- false for timed or special achievements, which are never reused across passes.
local function GetCrossPassInfo(achievementID)
	local info = crossPassInfo[achievementID];
	if info ~= nil then
		return info;
	end
	info = false;
	local resolvers = Achievements.criteriaResolvers;
	if resolvers.IsSpecialAchievementID and not resolvers.IsSpecialAchievementID(achievementID) then
		local typeSet, seenTrees, timed = {}, {}, false;
		local function walk(criteriaTreeID)
			if not criteriaTreeID or seenTrees[criteriaTreeID] then
				return;
			end
			seenTrees[criteriaTreeID] = true;
			local criteriaTree = CRITERIA_TREE_DATA[criteriaTreeID];
			local criteria = criteriaTree and CRITERIA_DATA[criteriaTree.criteriaID];
			if criteria then
				if criteria.type then
					typeSet[criteria.type] = true;
				end
				if criteria.startEvent and criteria.startEvent ~= 0 then
					timed = true;
				end
			end
			for _, childID in ipairs(CRITERIA_TREE_CHILDREN[criteriaTreeID] or {}) do
				walk(childID);
			end
		end
		walk(GetAchievementCriteriaRootID(ACHIEVEMENT_DATA[achievementID]));
		for _, criteriaTreeID in ipairs(CRITERIA_BY_ACHIEVEMENT[achievementID] or {}) do
			walk(criteriaTreeID);
		end
		if not timed then
			info = {};
			local sourceSet = {};
			local cacheBacked = resolvers.cacheBackedCriteriaTypeHandlers or {};
			for criteriaType in pairs(typeSet) do
				info[#info + 1] = criteriaType;
				for _, source in ipairs(cacheBacked[criteriaType] and cacheBacked[criteriaType].sources or {}) do
					sourceSet[source] = true;
				end
			end
			for source in pairs(sourceSet) do
				info[#info + 1] = source;
			end
		end
	end
	crossPassInfo[achievementID] = info;
	return info;
end

-- Non-completed results, kept across passes until one of their types or sources is stamped.
local function PrepareCrossPassCache()
	local resolvers = Achievements.criteriaResolvers;
	local operators = resolvers.originalCriteriaTreeOperatorHandlers;
	if not resolvers.savedOnlyCriteriaTypeHandlers or not operators or not Private.criteriaTypeStamps
		or Achievements.ResolveCriteriaTree ~= resolvers.originalResolveCriteriaTree
		or Achievements.ResolveSpecialAchievementState ~= resolvers.originalResolveSpecialAchievementState
		or resolvers.ResolveSpecialAchievementState ~= resolvers.originalResolveSpecialAchievementState then
		crossPassCache = nil;
		return nil;
	end
	local currentOperators = resolvers.criteriaTreeOperatorHandlers;
	for operator, handler in pairs(currentOperators) do
		if operators[operator] ~= handler then
			crossPassCache = nil;
			return nil;
		end
	end
	for operator, handler in pairs(operators) do
		if currentOperators[operator] ~= handler then
			crossPassCache = nil;
			return nil;
		end
	end
	local charDB, accountDB = rawget(_G, "AchievementsCharacterDB"), rawget(_G, "AchievementsDB");
	local faction = UnitFactionGroup("player");
	local cache = crossPassCache;
	if not cache or cache.charDB ~= charDB or cache.accountDB ~= accountDB or cache.faction ~= faction or cache.factionCheck ~= Private.IsAchievementForPlayerFaction then
		cache = { charDB = charDB, accountDB = accountDB, faction = faction, factionCheck = Private.IsAchievementForPlayerFaction, at = {}, completed = {}, quantity = {}, required = {} };
		crossPassCache = cache;
	end
	return cache;
end

local function IsCrossPassCacheable(achievementID)
	local info = GetCrossPassInfo(achievementID);
	if not info then
		return false;
	end
	local resolvers = Achievements.criteriaResolvers;
	local handlers, savedOnly, cacheBacked = resolvers.criteriaTypeHandlers, resolvers.savedOnlyCriteriaTypeHandlers, resolvers.cacheBackedCriteriaTypeHandlers or {};
	for index = 1, #info do
		local criteriaType = info[index];
		if type(criteriaType) == "number" and handlers[criteriaType] ~= savedOnly[criteriaType] then
			local entry = cacheBacked[criteriaType];
			if not entry or handlers[criteriaType] ~= entry.handler then
				return false;
			end
		end
	end
	return true;
end

local function IsCrossPassEntryValid(cache, achievementID)
	local at = cache.at[achievementID];
	if not at then
		return false;
	end
	local stamps = Private.criteriaTypeStamps;
	if (stamps.all or 0) > at then
		return false;
	end
	local info = GetCrossPassInfo(achievementID);
	for index = 1, #info do
		if (stamps[info[index]] or 0) > at then
			return false;
		end
	end
	return IsCrossPassCacheable(achievementID);
end

local function AddCriteriaRefreshTypes(criteriaTypes)
	if criteriaTypes == nil then
		return;
	end
	pendingCriteriaRefreshTypes = pendingCriteriaRefreshTypes or {};
	if type(criteriaTypes) == "table" then
		for key, value in pairs(criteriaTypes) do
			local criteriaType = tonumber(value) or (value == true and tonumber(key));
			if criteriaType then
				pendingCriteriaRefreshTypes[criteriaType] = true;
			end
		end
		return;
	end
	criteriaTypes = tonumber(criteriaTypes);
	if criteriaTypes then
		pendingCriteriaRefreshTypes[criteriaTypes] = true;
	end
end

local function BuildAchievementIDListForCriteriaTypes(criteriaTypes)
	local cache = GetAchievementCriteriaTypeCache();
	local seen = {};
	local achievementIDs = {};
	for criteriaType in pairs(criteriaTypes or {}) do
		for achievementID in pairs(cache[criteriaType] or {}) do
			if not seen[achievementID] then
				seen[achievementID] = true;
				tinsert(achievementIDs, achievementID);
			end
		end
	end
	table.sort(achievementIDs);
	return achievementIDs;
end

local function GetResultQuantity(result)
	return result and (result.rawQuantity or result.quantity) or 0;
end

local function ResolveStatisticChildResult(achievementID, criteriaTreeID)
	if not Achievements.ResolveCriteriaTree then
		return nil;
	end
	return Achievements.ResolveCriteriaTree(criteriaTreeID, achievementID);
end

local function ResolveStatisticQuantity(achievementID, criteriaTreeID)
	local criteriaTree = criteriaTreeID and CRITERIA_TREE_DATA[criteriaTreeID];
	if not criteriaTree then
		return 0, 1;
	end

	local childIDs = CRITERIA_TREE_CHILDREN[criteriaTreeID];
	if not childIDs or #childIDs == 0 then
		local result = ResolveStatisticChildResult(achievementID, criteriaTreeID);
		return GetResultQuantity(result), (result and result.requiredQuantity) or GetRequiredQuantity(criteriaTree), result and result.statLabel;
	end

	local operator = criteriaTree.operator or CRITERIA_TREE_OPERATOR.SINGLE;
	local quantity = 0;
	local requiredQuantity = criteriaTree.amount or 0;
	local statLabel;

	if operator == CRITERIA_TREE_OPERATOR.COUNT_DIRECT_CHILDREN then
		for _, childID in ipairs(childIDs) do
			local result = ResolveStatisticChildResult(achievementID, childID);
			if result and result.completed then
				quantity = quantity + 1;
			end
		end
		if requiredQuantity <= 0 then
			requiredQuantity = #childIDs;
		end
		return quantity, requiredQuantity;
	end

	if operator == CRITERIA_TREE_OPERATOR.SUM_CHILDREN or operator == CRITERIA_TREE_OPERATOR.SUM_CHILDREN_WEIGHT then
		for _, childID in ipairs(childIDs) do
			quantity = quantity + GetResultQuantity(ResolveStatisticChildResult(achievementID, childID));
		end
		return quantity, requiredQuantity > 0 and requiredQuantity or 1;
	end

	for _, childID in ipairs(childIDs) do
		local childResult = ResolveStatisticChildResult(achievementID, childID);
		local childQuantity = GetResultQuantity(childResult);
		if childQuantity > quantity then
			quantity = childQuantity;
			local childTree = CRITERIA_TREE_DATA[childID];
			statLabel = (childResult and childResult.statLabel) or (childTree and childTree.description);
			if statLabel == "" then
				statLabel = nil;
			end
		end
	end
	return quantity, requiredQuantity > 0 and requiredQuantity or 1, statLabel;
end

local function GetCriteriaInfoRecord(achievementID, criteriaIndex, criteriaTreeIDOverride, forceProgressBar)
	criteriaIndex = criteriaIndex or 1;
	local criteriaTreeID = criteriaTreeIDOverride or (CRITERIA_BY_ACHIEVEMENT[achievementID] and CRITERIA_BY_ACHIEVEMENT[achievementID][criteriaIndex]);
	local criteriaTree = criteriaTreeID and CRITERIA_TREE_DATA[criteriaTreeID];
	if not criteriaTree then
		return nil;
	end

	local criteria = CRITERIA_DATA[criteriaTree.criteriaID] or {
		id = criteriaTree.criteriaID or 0,
		type = 0,
		asset = 0,
		flags = 0,
	};
	local criteriaResult = Achievements.ResolveCriteriaTree(criteriaTreeID, achievementID) or {};
	local requiredQuantity = criteriaResult.requiredQuantity or GetRequiredQuantity(criteriaTree);
	local quantity = criteriaResult.quantity or 0;
	local flags = criteriaTree.flags or 0;
	if forceProgressBar then
		flags = AddFlag(flags, CRITERIA_TREE_FLAGS.PROGRESS_BAR);
	end

	return {
		criteriaString = GetCriteriaDescription(achievementID, criteriaTree),
		criteriaType = criteria.type or 0,
		completed = criteriaResult.completed == true,
		quantity = quantity,
		requiredQuantity = requiredQuantity,
		characterName = criteriaResult.characterName,
		flags = flags,
		assetID = criteria.asset or 0,
		quantityString = BuildQuantityString(quantity, requiredQuantity, criteriaTree),
		criteriaID = criteriaTree.criteriaID or 0,
		eligible = criteriaResult.eligible ~= false,
	};
end

local function EvaluateAchievementCriteriaStateUncached(achievementID)
	local achievement = ACHIEVEMENT_DATA[achievementID];
	local criteriaTreeID = GetAchievementCriteriaRootID(achievement);
	if not achievement or not Private.IsAchievementForPlayerFaction(achievement) then
		return nil;
	end
	if Achievements.ResolveSpecialAchievementState then
		local completed, quantity, requiredQuantity = Achievements.ResolveSpecialAchievementState(achievementID);
		if completed ~= nil then
			return completed == true, nil, nil, nil, quantity or (completed and 1 or 0), requiredQuantity or 1;
		end
	end
	if not criteriaTreeID then
		return nil;
	end

	evaluatingAchievements[achievementID] = true;
	local criteriaResult = Achievements.ResolveCriteriaTree(criteriaTreeID, achievementID);
	evaluatingAchievements[achievementID] = nil;
	if not criteriaResult then
		return nil;
	end
	if Private.IsStatisticAchievement(achievement) then
		return false, nil, nil, nil, criteriaResult.rawQuantity or criteriaResult.quantity or 0, criteriaResult.requiredQuantity or 1;
	end

	return criteriaResult.completed == true, nil, nil, nil, criteriaResult.quantity or 0, criteriaResult.requiredQuantity or 1;
end

-- One evaluation per achievement per pass; results that hit the cycle guard or saw a completion are not kept.
function Achievements.EvaluateAchievementCriteriaState(achievementID)
	if evaluatingAchievements[achievementID] then
		evaluationGuardHits = evaluationGuardHits + 1;
		return nil;
	end
	local memo = refreshEvaluationMemo;
	if memo and memo.at ~= GetTime() then
		memo = nil;
		refreshEvaluationMemo = nil;
	end
	if not memo then
		return EvaluateAchievementCriteriaStateUncached(achievementID);
	end
	if memo.generation ~= Private.completionGeneration then
		memo.generation = Private.completionGeneration;
		memo.completed, memo.quantity, memo.required = {}, {}, {};
	end
	local cached = memo.completed[achievementID];
	if cached ~= nil then
		if cached == MEMO_NIL then
			return nil;
		end
		return cached, nil, nil, nil, memo.quantity[achievementID], memo.required[achievementID];
	end
	local cross = memo.cross;
	if cross and IsCrossPassEntryValid(cross, achievementID) then
		cached = cross.completed[achievementID];
		memo.completed[achievementID] = cached;
		memo.quantity[achievementID] = cross.quantity[achievementID];
		memo.required[achievementID] = cross.required[achievementID];
		if cached == MEMO_NIL then
			return nil;
		end
		return cached, nil, nil, nil, cross.quantity[achievementID], cross.required[achievementID];
	end
	local guardHits = evaluationGuardHits;
	local inputTick = Private.criteriaInputTick;
	local resolvers = Achievements.criteriaResolvers;
	local parentVolatile = resolvers.evaluationVolatile;
	resolvers.evaluationVolatile = false;
	local completed, month, day, year, quantity, requiredQuantity = EvaluateAchievementCriteriaStateUncached(achievementID);
	local volatile = resolvers.evaluationVolatile;
	resolvers.evaluationVolatile = parentVolatile or volatile;
	if evaluationGuardHits == guardHits and memo.generation == Private.completionGeneration and refreshEvaluationMemo == memo and month == nil and day == nil and year == nil then
		if completed == nil then
			memo.completed[achievementID] = MEMO_NIL;
		else
			memo.completed[achievementID] = completed;
			memo.quantity[achievementID] = quantity;
			memo.required[achievementID] = requiredQuantity;
		end
		if cross and completed ~= true and not volatile and crossPassCache == cross and IsCrossPassCacheable(achievementID) then
			cross.at[achievementID] = inputTick;
			cross.completed[achievementID] = memo.completed[achievementID];
			cross.quantity[achievementID] = quantity;
			cross.required[achievementID] = requiredQuantity;
		end
	end
	return completed, month, day, year, quantity, requiredQuantity;
end

function Achievements.GetStatisticQuantityValue(statisticID)
	local statistic = statisticID and ACHIEVEMENT_DATA[statisticID];
	if not statistic or not Private.IsStatisticAchievement(statistic) then
		return nil;
	end

	local criteriaTreeID = GetAchievementCriteriaRootID(statistic);
	if not criteriaTreeID then
		return 0;
	end

	local quantity, _, statLabel = ResolveStatisticQuantity(statisticID, criteriaTreeID);
	return quantity or 0, statLabel;
end

function Achievements.FormatStatisticQuantityString(statisticID, quantity, statLabel)
	local statistic = statisticID and ACHIEVEMENT_DATA[statisticID];
	if not statistic or not Private.IsStatisticAchievement(statistic) then
		return nil;
	end

	local criteriaTreeID = GetAchievementCriteriaRootID(statistic);
	if not criteriaTreeID then
		return "--";
	end

	return BuildStatisticQuantityString(statistic, quantity, criteriaTreeID, statLabel);
end

function Achievements.GetStatisticQuantityString(statisticID)
	local quantity, statLabel = Achievements.GetStatisticQuantityValue(statisticID);
	if quantity == nil then
		return nil;
	end
	return Achievements.FormatStatisticQuantityString(statisticID, quantity, statLabel);
end

function Achievements.GetStatisticTransportString(statisticID)
	local statistic = statisticID and ACHIEVEMENT_DATA[statisticID];
	if not statistic or not Private.IsStatisticAchievement(statistic) then
		return nil;
	end

	local quantity, statLabel = Achievements.GetStatisticQuantityValue(statisticID);
	if quantity == nil then
		return nil;
	end

	if HasAchievementFlag(statistic, ACHIEVEMENT_FLAGS.AVERAGE) then
		return "s" .. HexEncodeTransport(Achievements.FormatStatisticQuantityString(statisticID, quantity, statLabel));
	end

	local text = "n" .. tostring(math.floor(tonumber(quantity) or 0));
	if statLabel and statLabel ~= "" then
		text = text .. ":" .. HexEncodeTransport(statLabel);
	end
	return text;
end

function Achievements.FormatStatisticTransportString(statisticID, transportValue)
	if type(transportValue) ~= "string" or transportValue == "" then
		return "--";
	end

	local mode = string.sub(transportValue, 1, 1);
	local payload = string.sub(transportValue, 2);
	if mode == "s" then
		return HexDecodeTransport(payload) or "--";
	elseif mode == "n" then
		local quantityText, statLabelHex = payload:match("^(%-?%d+):?(%x*)$");
		local statLabel = HexDecodeTransport(statLabelHex);
		return Achievements.FormatStatisticQuantityString(statisticID, tonumber(quantityText) or 0, statLabel) or "--";
	end

	return "--";
end

function Achievements.GetAchievementNumCriteria(achievementID)
	local achievement = achievementID and ACHIEVEMENT_DATA[achievementID];
	if HasAchievementFlag(achievement, ACHIEVEMENT_FLAGS.PROGRESS_BAR) and GetAchievementCriteriaRootID(achievement) then
		return 1;
	end

	local indices = GetDisplayableCriteriaIndices(achievementID);
	return indices and #indices or 0;
end

function Achievements.GetAchievementCriteriaInfo(achievementID, criteriaIndex)
	if not achievementID then
		return nil;
	end

	if not ACHIEVEMENT_DATA[achievementID] and ACHIEVEMENT_BY_CRITERIA[achievementID] then
		achievementID = ACHIEVEMENT_BY_CRITERIA[achievementID];
	end

	local achievement = ACHIEVEMENT_DATA[achievementID];
	if not achievement or not Private.IsAchievementForPlayerFaction(achievement) then
		return nil;
	end

	if HasAchievementFlag(achievement, ACHIEVEMENT_FLAGS.PROGRESS_BAR) then
		local criteriaInfo = GetCriteriaInfoRecord(achievementID, 1, GetAchievementCriteriaRootID(achievement), true);
		if not criteriaInfo then
			return nil;
		end

		return criteriaInfo.criteriaString,
			criteriaInfo.criteriaType,
			criteriaInfo.completed,
			criteriaInfo.quantity,
			criteriaInfo.requiredQuantity,
			criteriaInfo.characterName,
			criteriaInfo.flags,
			criteriaInfo.assetID,
			criteriaInfo.quantityString,
			criteriaInfo.criteriaID,
			criteriaInfo.eligible;
	end

	local indices = GetDisplayableCriteriaIndices(achievementID);
	local rawIndex = indices and indices[criteriaIndex];
	local criteriaInfo = rawIndex and GetCriteriaInfoRecord(achievementID, rawIndex);
	if not criteriaInfo then
		return nil;
	end

	return criteriaInfo.criteriaString,
		criteriaInfo.criteriaType,
		criteriaInfo.completed,
		criteriaInfo.quantity,
		criteriaInfo.requiredQuantity,
		criteriaInfo.characterName,
		criteriaInfo.flags,
		criteriaInfo.assetID,
		criteriaInfo.quantityString,
		criteriaInfo.criteriaID,
		criteriaInfo.eligible;
end

function Achievements.GetAchievementCriteriaProgressPayload(achievementID)
	local numCriteria = Achievements.GetAchievementNumCriteria and Achievements.GetAchievementNumCriteria(achievementID) or 0;
	if numCriteria <= 0 then
		return "";
	end

	local payload = { "b" };
	for i = 1, numCriteria do
		local _, _, completed = Achievements.GetAchievementCriteriaInfo(achievementID, i);
		payload[#payload + 1] = completed and "1" or "0";
	end
	return table.concat(payload);
end

function Achievements.GetAchievementInfoFromCriteria(criteriaID)
	local achievementID = ACHIEVEMENT_BY_CRITERIA[criteriaID];
	if achievementID then
		local achievement = ACHIEVEMENT_DATA[achievementID];
		if achievement and Private.IsAchievementForPlayerFaction(achievement) then
			return achievement.id, achievement.name;
		end
	end

	return nil;
end

local function GetRefreshCandidateOwner(achievementID)
	local owner = refreshCandidateOwner[achievementID];
	if owner == nil then
		local achievement = ACHIEVEMENT_DATA[achievementID];
		if not achievement or Private.IsStatisticAchievement(achievement) then
			owner = false;
		elseif Private.IsAccountWideAchievement(achievementID) then
			owner = "account";
		else
			owner = "character";
		end
		refreshCandidateOwner[achievementID] = owner;
	end
	return owner;
end

local function IsAchievementOpenForRefresh(achievementID, accountDB, characterDB)
	local owner = GetRefreshCandidateOwner(achievementID);
	if not owner then
		return false;
	end
	local db = owner == "account" and accountDB or characterDB;
	local completions = type(db) == "table" and db.completed;
	local record = completions and completions[achievementID];
	if record == nil then
		return true;
	end
	local stamp = knownCompleteStamps[achievementID];
	if knownCompleteRecords[achievementID] == record and stamp and type(record) == "table" and stamp[1] == record._i and stamp[2] == record.ts then
		return false;
	end
	local savedCompletions = Private.GetSavedCompletions(achievementID);
	record = savedCompletions[achievementID];
	if Private.IsSavedCompletionComplete(record) then
		knownCompleteRecords[achievementID] = record;
		knownCompleteStamps[achievementID] = { record._i, record.ts };
		return false;
	end
	return true;
end

local function RefreshCriteriaAchievementIDs(achievementIDs, showAlerts, scope)
	local debugEnabled = IsCriteriaDebugEnabled();
	local startedAt = debugEnabled and GetDebugMilliseconds();
	local evaluatedCount = 0;
	local completedCount = 0;
	refreshEvaluationMemo = { at = GetTime(), generation = Private.completionGeneration, completed = {}, quantity = {}, required = {}, cross = PrepareCrossPassCache() };

	local accountDB, characterDB = rawget(_G, "AchievementsDB"), rawget(_G, "AchievementsCharacterDB");
	for _, achievementID in ipairs(achievementIDs) do
		if IsAchievementOpenForRefresh(achievementID, accountDB, characterDB) then
			evaluatedCount = evaluatedCount + 1;
			local completed = Achievements.EvaluateAchievementCriteriaState(achievementID);
			if completed then
				if Achievements.markAchievementComplete(achievementID, showAlerts) then
					completedCount = completedCount + 1;
				end
			end
		end
	end

	if Private.DispatchFrameEvent then
		Private.DispatchFrameEvent(rawget(_G, "AchievementsFrameAchievements"), "CRITERIA_UPDATE");
		Private.DispatchFrameEvent(rawget(_G, "AchievementsFrameStats"), "CRITERIA_UPDATE");
	end
	-- A typed pass changes the tracker only through its own achievements or a completion.
	local updateTracker = scope ~= "criteria-types" or completedCount > 0;
	if not updateTracker then
		local tracked = Private.state and Private.state.trackedAchievements;
		if tracked and next(tracked) ~= nil then
			for _, achievementID in ipairs(achievementIDs) do
				if tracked[achievementID] then
					updateTracker = true;
					break;
				end
			end
		end
	end
	if updateTracker and Achievements.WatchFrame_Update then
		Achievements.WatchFrame_Update();
	end
	refreshEvaluationMemo = nil;
	if debugEnabled then
		DebugCriteria("refresh showAlerts=" .. tostring(showAlerts == true) .. " scope=" .. tostring(scope or "all") .. " evaluated=" .. tostring(evaluatedCount) .. " completed=" .. tostring(completedCount) .. " ms=" .. string.format("%.1f", GetDebugMilliseconds() - startedAt));
	end
end

function Achievements.RefreshCriteriaAchievements(showAlerts)
	if not runningScheduledCriteriaRefresh then
		Achievements.ScheduleCriteriaRefresh(showAlerts, 0.15, "direct");
		return;
	end
	runningScheduledCriteriaRefresh = nil;
	RefreshCriteriaAchievementIDs(GetAllAchievementIDs(), showAlerts, "all");
end

function Achievements.RefreshCriteriaAchievementsForCriteriaTypes(criteriaTypes, showAlerts)
	if not runningScheduledCriteriaRefresh then
		Achievements.ScheduleCriteriaTypeRefresh(criteriaTypes, showAlerts, 0.15, "criteria-type");
		return;
	end
	runningScheduledCriteriaRefresh = nil;
	local normalizedTypes = {};
	if type(criteriaTypes) == "table" then
		for key, value in pairs(criteriaTypes) do
			local criteriaType = tonumber(value) or (value == true and tonumber(key));
			if criteriaType then
				normalizedTypes[criteriaType] = true;
			end
		end
	else
		criteriaTypes = tonumber(criteriaTypes);
		if criteriaTypes then
			normalizedTypes[criteriaTypes] = true;
		end
	end
	RefreshCriteriaAchievementIDs(BuildAchievementIDListForCriteriaTypes(normalizedTypes), showAlerts, "criteria-types");
end

local function IsPlayerInCombat()
	return InCombatLockdown ~= nil and InCombatLockdown() == true;
end

local function GetFullRefreshInterval()
	if Private.suppressFirstLoginAchievementNotifications == true or (Private.silentBackfillDepth or 0) > 0 then
		return 0;
	end
	return IsPlayerInCombat() and FULL_REFRESH_COMBAT_INTERVAL or FULL_REFRESH_MIN_INTERVAL;
end

local function FinishScheduledCriteriaRefresh(completionGeneration)
	runningScheduledCriteriaRefresh = nil;
	-- Metas, point totals and special achievements may depend on what this pass completed.
	if Private.completionGeneration ~= completionGeneration then
		Achievements.ScheduleCriteriaRefresh(false, 0.15, "completion");
	end
end

local function RunScheduledFullCriteriaRefresh()
	fullRefreshTimerPending = nil;
	if not pendingCriteriaRefreshFull then
		return;
	end
	local showAlerts = pendingCriteriaRefreshShowAlerts == true;
	pendingCriteriaRefreshFull = nil;
	pendingCriteriaRefreshShowAlerts = nil;
	pendingCriteriaRefreshTypes = nil;
	if IsCriteriaDebugEnabled() then
		DebugCriteria("scheduled full refresh showAlerts=" .. tostring(showAlerts) .. " reasons=" .. TakeCriteriaRefreshReasons());
	end
	lastFullRefreshAt = GetTime();
	local completionGeneration = Private.completionGeneration;
	runningScheduledCriteriaRefresh = true;
	Achievements.RefreshCriteriaAchievements(showAlerts);
	FinishScheduledCriteriaRefresh(completionGeneration);
end

local function RunScheduledTypedCriteriaRefresh()
	typedRefreshTimerPending = nil;
	local criteriaTypes = pendingCriteriaRefreshTypes;
	if not criteriaTypes then
		return;
	end
	-- A full pass due right after this one covers the types.
	if fullRefreshTimerPending and fullRefreshDueAt and fullRefreshDueAt - GetTime() <= TYPED_REFRESH_MERGE_WINDOW then
		return;
	end
	local showAlerts = pendingCriteriaRefreshShowAlerts == true;
	pendingCriteriaRefreshTypes = nil;
	if not pendingCriteriaRefreshFull then
		pendingCriteriaRefreshShowAlerts = nil;
	end
	if IsCriteriaDebugEnabled() then
		DebugCriteria("scheduled typed refresh showAlerts=" .. tostring(showAlerts) .. " reasons=" .. TakeCriteriaRefreshReasons());
	end
	local completionGeneration = Private.completionGeneration;
	runningScheduledCriteriaRefresh = true;
	Achievements.RefreshCriteriaAchievementsForCriteriaTypes(criteriaTypes, showAlerts);
	FinishScheduledCriteriaRefresh(completionGeneration);
end

-- Full passes keep a minimum gap (longer in combat); requests inside the gap merge into one trailing pass.
function Achievements.ScheduleCriteriaRefresh(showAlerts, delay, reason)
	if showAlerts then
		pendingCriteriaRefreshShowAlerts = true;
	end
	pendingCriteriaRefreshFull = true;
	AddCriteriaRefreshReason(reason);
	if fullRefreshTimerPending then
		return;
	end
	fullRefreshTimerPending = true;
	local wait = delay or 0.15;
	if lastFullRefreshAt then
		wait = math.max(wait, lastFullRefreshAt + GetFullRefreshInterval() - GetTime());
	end
	fullRefreshDueAt = GetTime() + wait;
	C_Timer.After(wait, RunScheduledFullCriteriaRefresh);
end

function Achievements.ScheduleCriteriaTypeRefresh(criteriaTypes, showAlerts, delay, reason)
	-- Safety net for handlers that read live state outside the requested types.
	if lastFullRefreshAt and GetTime() - lastFullRefreshAt >= FULL_REFRESH_SAFETY_INTERVAL and not IsPlayerInCombat() then
		Achievements.ScheduleCriteriaRefresh(showAlerts, delay, reason);
		return;
	end
	if showAlerts then
		pendingCriteriaRefreshShowAlerts = true;
	end
	AddCriteriaRefreshTypes(criteriaTypes);
	AddCriteriaRefreshReason(reason);
	if typedRefreshTimerPending then
		return;
	end
	typedRefreshTimerPending = true;
	C_Timer.After(delay or 0.15, RunScheduledTypedCriteriaRefresh);
end

function Achievements.GetSummaryAchievementIDs()
	local summaryAchievementIDs = {};
	for achievementID, achievement in pairs(ACHIEVEMENT_DATA) do
		local criteriaTreeIDs = CRITERIA_BY_ACHIEVEMENT[achievementID];
		if criteriaTreeIDs and #criteriaTreeIDs == 1 and not Private.IsFeatOfStrengthAchievement(achievement) and not Private.IsStatisticAchievement(achievement) and Private.ShouldShowAchievementInUI(achievementID) then
			local criteriaTree = CRITERIA_TREE_DATA[criteriaTreeIDs[1]];
			local criteria = criteriaTree and CRITERIA_DATA[criteriaTree.criteriaID];
			if criteria and criteria.type == CRITERIA_TYPE_REACH_LEVEL and Private.IsAchievementForPlayerFaction(achievement) then
				tinsert(summaryAchievementIDs, achievementID);
			end
		end
	end

	table.sort(summaryAchievementIDs, function(leftID, rightID)
		local left = ACHIEVEMENT_DATA[leftID];
		local right = ACHIEVEMENT_DATA[rightID];
		return (left.sort or leftID) < (right.sort or rightID);
	end);

	while #summaryAchievementIDs > 5 do
		tremove(summaryAchievementIDs);
	end

	return summaryAchievementIDs;
end