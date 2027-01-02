-- Forever: native exploration and combat criteria.

local Achievements = _G.Achievements;
if not Achievements then
	error("Achievements: Achievements.lua must load before AchievementsForeverCriteria.lua");
end

local Resolvers = Achievements.criteriaResolvers;
local Private = Achievements.private;
local CRITERIA_TYPE = Resolvers.criteriaTypes;
local CRITERIA_START_EVENT = Resolvers.criteriaStartEvents;
local CRITERIA_FAIL_EVENT = Resolvers.criteriaFailEvents;

local KILL_DEDUPE_WINDOW = 600;
local NAME_KILL_WINDOW = 5;
local ENGAGED_WINDOW = 300;
local COMBAT_GRACE = 3;
local RECAP_ATTEMPTS = 8;
local RECAP_RETRY_DELAY = 0.25;
local RECAP_MAX_AGE = 10;
local PRUNE_INTERVAL = 60;
local PENDING_DEAD_WINDOW = 30;
local SOLO_LOOT_WINDOW = 60;
local METER_SESSION_WINDOW = 3600;
local NAME_CACHE_LIMIT = 2000;
local GATHER_CAST_WINDOW = 10;
local GATHER_LOOT_WINDOW = 2;
local LOOTED_CORPSE_WINDOW = 3600;
-- A creature credited without a GUID stands for its next GUID credit within `match` s, or within `window` s for a corpse looted or not seen alive since.
local BLIND_XP_LINE = { match = NAME_KILL_WINDOW, window = 600 };
local BLIND_ENCOUNTER = { match = KILL_DEDUPE_WINDOW, window = 3600 };
-- Forever 1.60.1 spells with a SKINNING (true) or PICKPOCKET ("pocket") effect.
local GATHER_LOOT_SPELLS = {
	[921] = "pocket", [5967] = "pocket",
	[8613] = true, [8617] = true, [8618] = true, [10768] = true,
	[1235230] = true, [1235236] = true, [1235244] = true,
};

local creditedKills = {};
local creditedCreatureAt = {};
local blindCredits = {};
local recentXPChecks = {};
local pendingXP = {};
local TOTAL_KILL_CRITERION = 4944;
local XP_KILL_CRITERION = 4946;
local engagedUnits = {};
local pendingDeadUnits = {};
local creatureIDByName = {};
local playerGUIDByName = {};
local playerGUIDByFirstName = {};
local dataCreatureIDByName;
local lastCombatEndedAt = 0;
local lastPruneAt = 0;
local xpGainPatterns;
local honorGainPatterns;
local incomingAuraAssets;
local knownIncomingAuras = {};
local meterTotals = {};
local pendingMeterSessions = {};
local pendingDeath;
local activeEncounter;
local gatherCast;
local gatherLootWindow = false;
local lootedCorpses = {};
local tapDeniedUnits = {};

local IsSecret = Private.IsSecret;

-- Zul'Gurub has an exploration criterion but no map tile in Forever.
local nativeInfo = GetAchievementInfo;
local nativeCriterion = GetAchievementCriteriaInfoByID;
function Resolvers.MergeNativeExploration(explored, zone)
	local data = Private.data;
	local trees = data.criteriaByAchievement[zone];
	local first = trees and data.criteriaTrees[trees[1]];
	local criterion = first and data.criteria[first.criteriaID];
	if not nativeInfo or not criterion or criterion.type ~= CRITERIA_TYPE.REVEAL_WORLD_MAP_OVERLAY then
		return false;
	end

	local id, _, _, complete, _, _, _, _, _, _, _, guild, earnedByMe = nativeInfo(zone);
	if IsSecret(id) or id ~= zone or IsSecret(guild) or guild or IsSecret(complete) or type(complete) ~= "boolean" then
		return false;
	end
	if complete and (IsSecret(earnedByMe) or earnedByMe ~= true) then
		return false;
	end

	local changed = false;
	for _, tree in ipairs(trees) do
		local criterionID = data.criteriaTrees[tree].criteriaID;
		local row = data.criteria[criterionID];
		if row and row.type == CRITERIA_TYPE.REVEAL_WORLD_MAP_OVERLAY and not explored[row.asset] then
			local earned = complete;
			if not earned and nativeCriterion then
				local _, kind, done, _, _, _, _, asset, _, returnedID = nativeCriterion(zone, criterionID);
				earned = not IsSecret(done) and done == true and not IsSecret(kind) and kind == row.type
					and not IsSecret(asset) and asset == row.asset and not IsSecret(returnedID) and returnedID == criterionID;
			end
			if earned then
				explored[row.asset] = true;
				changed = true;
			end
		end
	end
	return changed;
end

local function PruneExpired(entries, now, window)
	for key, entry in pairs(entries) do
		local at = type(entry) == "table" and entry.at or entry;
		if now - at > (type(entry) == "table" and entry.window or window) then
			entries[key] = nil;
		end
	end
end

local function CapNameCache(cache)
	local count = 0;
	for _ in pairs(cache) do
		count = count + 1;
		if count > NAME_CACHE_LIMIT then
			wipe(cache);
			return;
		end
	end
end

local function PruneState(now)
	if now - lastPruneAt < PRUNE_INTERVAL then
		return;
	end
	lastPruneAt = now;
	PruneExpired(creditedKills, now, KILL_DEDUPE_WINDOW);
	PruneExpired(creditedCreatureAt, now, KILL_DEDUPE_WINDOW);
	for creatureID, tokens in pairs(blindCredits) do
		for index = #tokens, 1, -1 do
			if now - tokens[index].at > tokens[index].window then
				table.remove(tokens, index);
			end
		end
		if #tokens == 0 then
			blindCredits[creatureID] = nil;
		end
	end
	PruneExpired(engagedUnits, now, ENGAGED_WINDOW);
	PruneExpired(pendingDeadUnits, now, PENDING_DEAD_WINDOW);
	PruneExpired(lootedCorpses, now, LOOTED_CORPSE_WINDOW);
	PruneExpired(tapDeniedUnits, now, LOOTED_CORPSE_WINDOW);
	for sessionID, totals in pairs(meterTotals) do
		if not pendingMeterSessions[sessionID] and now - (totals.at or 0) > METER_SESSION_WINDOW then
			meterTotals[sessionID] = nil;
		end
	end
	CapNameCache(creatureIDByName);
	CapNameCache(playerGUIDByName);
	CapNameCache(playerGUIDByFirstName);
end

local function SaveEntries(entries, now, serverNow, window)
	local saved;
	for key, entry in pairs(entries) do
		local at = type(entry) == "table" and entry.at or entry;
		local keep = type(entry) == "table" and entry.window or window;
		if now - at <= keep then
			local savedAt = serverNow - math.floor(now - at);
			saved = saved or {};
			saved[key] = type(entry) == "table" and { at = savedAt, window = keep } or savedAt;
		end
	end
	return saved;
end

local function RestoreEntries(entries, saved, now, serverNow, window)
	if type(saved) ~= "table" then
		return;
	end
	for key, entry in pairs(saved) do
		local savedAt = tonumber(type(entry) == "table" and entry.at or entry);
		local keep = type(entry) == "table" and math.min(tonumber(entry.window) or 0, window) or window;
		if savedAt and entries[key] == nil and serverNow - savedAt <= keep then
			local at = now - math.max(serverNow - savedAt, 0);
			entries[key] = type(entry) == "table" and { at = at, window = keep } or at;
		end
	end
end

local function SaveBlindCredits(now, serverNow)
	local saved;
	for creatureID, tokens in pairs(blindCredits) do
		for _, token in ipairs(tokens) do
			if now - token.at <= token.window then
				saved = saved or {};
				saved[creatureID] = saved[creatureID] or {};
				table.insert(saved[creatureID], {
					at = serverNow - math.floor(now - token.at), match = token.match, window = token.window,
					xpAt = token.xpAt and serverNow - math.floor(now - token.xpAt),
				});
			end
		end
	end
	return saved;
end

local function RestoreBlindCredits(saved, now, serverNow)
	if type(saved) ~= "table" then
		return;
	end
	for key, tokens in pairs(saved) do
		local creatureID = tonumber(key);
		if creatureID and type(tokens) == "table" and not blindCredits[creatureID] then
			for _, token in ipairs(tokens) do
				local savedAt = type(token) == "table" and tonumber(token.at);
				local window = savedAt and math.min(tonumber(token.window) or 0, BLIND_ENCOUNTER.window);
				if savedAt and serverNow - savedAt <= window then
					blindCredits[creatureID] = blindCredits[creatureID] or {};
					local xpAt = tonumber(token.xpAt);
					table.insert(blindCredits[creatureID], {
						at = now - math.max(serverNow - savedAt, 0), match = math.min(tonumber(token.match) or 0, window), window = window,
						xpAt = xpAt and now - math.max(serverNow - xpAt, 0),
					});
				end
			end
		end
	end
end

local function EncounterMap()
	if not GetInstanceInfo then return; end
	local _, kind, _, _, _, _, _, mapID = GetInstanceInfo();
	if IsSecret(kind) or (kind ~= "party" and kind ~= "raid") or IsSecret(mapID) or type(mapID) ~= "number" or mapID <= 0 then return; end
	return mapID;
end

-- Saved as server times: GetTime restarts with the computer.
local function SaveKillCredit()
	local db = rawget(_G, "AchievementsCharacterDB");
	if type(db) ~= "table" then
		return;
	end
	local now, serverNow = GetTime(), GetServerTime();
	local saved = {
		lootedCorpses = SaveEntries(lootedCorpses, now, serverNow, LOOTED_CORPSE_WINDOW),
		tapDeniedUnits = SaveEntries(tapDeniedUnits, now, serverNow, LOOTED_CORPSE_WINDOW),
		creditedKills = SaveEntries(creditedKills, now, serverNow, KILL_DEDUPE_WINDOW),
		creditedCreatureAt = SaveEntries(creditedCreatureAt, now, serverNow, KILL_DEDUPE_WINDOW),
		blindCredits = SaveBlindCredits(now, serverNow),
	};
	if activeEncounter and activeEncounter.mapID then
		saved.encounter = { id = activeEncounter.id, mapID = activeEncounter.mapID, at = serverNow - math.floor(now - activeEncounter.at) };
	end
	db.foreverKillCredit = next(saved) and saved or nil;
end

local function RestoreKillCredit()
	local db = rawget(_G, "AchievementsCharacterDB");
	local saved = type(db) == "table" and db.foreverKillCredit;
	if type(saved) ~= "table" then
		return;
	end
	local now, serverNow = GetTime(), GetServerTime();
	RestoreEntries(lootedCorpses, saved.lootedCorpses, now, serverNow, LOOTED_CORPSE_WINDOW);
	RestoreEntries(tapDeniedUnits, saved.tapDeniedUnits, now, serverNow, LOOTED_CORPSE_WINDOW);
	RestoreEntries(creditedKills, saved.creditedKills, now, serverNow, KILL_DEDUPE_WINDOW);
	RestoreEntries(creditedCreatureAt, saved.creditedCreatureAt, now, serverNow, KILL_DEDUPE_WINDOW);
	RestoreBlindCredits(saved.blindCredits, now, serverNow);
end

-- A reload during a new pull must not turn its kill into a duplicate of the previous run.
local function ResumeEncounter(reloading)
	local saved = AchievementsCharacterDB and AchievementsCharacterDB.foreverKillCredit;
	if type(saved) ~= "table" then return; end
	local encounter = saved.encounter;
	saved.encounter = nil;
	if IsSecret(reloading) or reloading ~= true or type(encounter) ~= "table"
		or type(encounter.id) ~= "number" or type(encounter.at) ~= "number"
		or not encounter.mapID or encounter.mapID ~= EncounterMap() then return; end
	local age = GetServerTime() - encounter.at;
	if age < 0 or age > KILL_DEDUPE_WINDOW then return; end
	return { id = encounter.id, mapID = encounter.mapID, at = GetTime() - age };
end

local function ScheduleRefresh(refreshTypes, reason)
	if refreshTypes then
		Resolvers.ScheduleCriteriaTypesRefresh(refreshTypes, true, 0.15, reason);
	end
end

-- A solo dungeon can hide unit identities but still show a named XP kill.
-- A corpse normally corroborates the kill. Empty loot needs an independent XP gain.
local soloFight;
local function SoloInstance()
	local _, kind, _, _, _, _, _, id = GetInstanceInfo();
	if IsSecret(kind) or kind ~= "party" or IsSecret(id) or type(id) ~= "number" or id <= 0 then return; end
	local grouped = IsInGroup();
	if not IsSecret(grouped) and grouped == false then return id; end
end

local function PlayerXP()
	local ok, xp = pcall(UnitXP, "player");
	if ok and not IsSecret(xp) and type(xp) == "number" then return xp; end
end

local function ObserveSoloTarget()
	local fight = soloFight;
	if not fight or not fight.startXP or not UnitExists("target") then return; end
	local denied, dead, hostile = UnitIsTapDenied("target"), UnitIsDead("target"), UnitCanAttack("player", "target");
	if not IsSecret(UnitGUID("target")) or not IsSecret(UnitName("target")) or IsSecret(denied) or denied ~= false then
		fight.startXP = nil;
	elseif not fight.line and not IsSecret(dead) and dead == false and not IsSecret(hostile) and hostile == true then
		fight.hiddenTarget = true;
	end
end

local function ObserveSoloXP()
	local fight = soloFight;
	if not fight or not fight.startXP then return; end
	local xp = PlayerXP();
	if not xp or xp < fight.startXP or (fight.endXP and xp ~= fight.endXP) then
		fight.startXP = nil;
	elseif xp > fight.startXP and not fight.endXP then
		fight.endXP, fight.xpAt = xp, GetTime();
	end
end

local function ExactSoloXP(fight)
	return fight.hiddenTarget and fight.startXP and fight.endXP and fight.endXP - fight.startXP == fight.amount
		and math.abs(fight.xpAt - fight.line) <= COMBAT_GRACE and PlayerXP() == fight.endXP;
end

local function BeginSoloFight()
	soloFight = nil;
	local id = SoloInstance();
	local level = UnitLevel("player");
	if id and not IsSecret(level) and type(level) == "number" then
		soloFight = { instance = id, level = level, startXP = PlayerXP() };
		ObserveSoloTarget();
	end
end

local function UnassignedXP(name, amount)
	if not soloFight then return; end
	local now = GetTime();
	if soloFight.line or (soloFight.ended and now - soloFight.ended > COMBAT_GRACE) then
		soloFight = nil;
		return;
	end
	soloFight.line, soloFight.name, soloFight.amount = now, name, amount;
end

local function ConfirmSoloLoot()
	local fight = soloFight;
	soloFight = nil;
	if not fight or not fight.ended or not fight.line or math.abs(fight.line - fight.ended) > COMBAT_GRACE
		or SoloInstance() ~= fight.instance then return; end
	local level = UnitLevel("player");
	if IsSecret(level) or level ~= fight.level then return; end
	if not fight.check then
		-- An empty window has no GUID. Award only the two aggregate counters.
		if fight.bossName or fight.guid or fight.sawSlots or not fight.emptyAt
			or fight.emptyAt - fight.line > SOLO_LOOT_WINDOW or not ExactSoloXP(fight) then return; end
		for _, id in ipairs({ TOTAL_KILL_CRITERION, XP_KILL_CRITERION }) do
			local criterion = AchievementsData and AchievementsData.criteria[id];
			if not criterion or not Resolvers.CriteriaAttemptActive(criterion) then return; end
		end
		if not Resolvers.IncrementCriteriaProgress(TOTAL_KILL_CRITERION, 1) then return; end
	else
		if fight.check.eligible or (fight.lootAt or fight.check.at) - fight.line > SOLO_LOOT_WINDOW then return; end
		if fight.bossName and (not fight.lootAt or fight.name ~= fight.bossName or math.abs(fight.check.at - fight.line) > COMBAT_GRACE) then return; end
		if fight.trivial and not ExactSoloXP(fight) then return; end
	end
	if Resolvers.IncrementCriteriaProgress(XP_KILL_CRITERION, 1) then
		if fight.check then fight.check.eligible = true; end
		ScheduleRefresh(Resolvers.MarkCriteriaRefreshType(nil, CRITERIA_TYPE.KILL_ANY_NPC), "forever-loot-xp");
	end
end

-- A later live engagement after the death event grace period proves a different kill.
local function TakeBlindCredit(creatureID, now, aliveAt, trivial)
	local tokens = blindCredits[creatureID];
	local pick;
	for index, token in ipairs(tokens or {}) do
		local age = now - token.at;
		local matches = age < math.min(token.match, NAME_KILL_WINDOW) or (age < token.window and not (aliveAt and aliveAt > token.at));
		if matches and not (trivial and token.xpAt) then
			if soloFight and token == soloFight.bossToken then
				pick = index;
				break;
			end
			if not pick or token.at + token.window < tokens[pick].at + tokens[pick].window then
				pick = index;
			end
		end
	end
	if not pick then
		return false;
	end
	local token = table.remove(tokens, pick);
	if #tokens == 0 then
		blindCredits[creatureID] = nil;
	end
	return token;
end

local function TakeLootXP(creatureID, aliveAt, token)
	for index, check in ipairs(recentXPChecks) do
		if check.lootAt and check.id == creatureID and (not aliveAt or aliveAt <= check.lootAt) then
			if token then
				-- Loot order can differ from kill order. Leave the newer line for a later victim.
				check.lootAt = math.max(check.lootAt, token.xpAt or 0);
				return false;
			end
			table.remove(recentXPChecks, index);
			return true;
		end
	end
	if token and aliveAt and aliveAt > (token.xpAt or 0) then
		for _, id in pairs(pendingXP) do if id == creatureID then return; end end
		-- A later corpse cannot substantiate repeated XP messages.
		for index = #recentXPChecks, 1, -1 do
			local check = recentXPChecks[index];
			if check.id == creatureID and check.lootAt then table.remove(recentXPChecks, index); end
		end
	end
end

local function CreditCreatureKill(guid, creatureID, blindSource, fromLoot, xpAt, encounterStart)
	if not fromLoot and blindSource ~= BLIND_ENCOUNTER then soloFight = nil; end
	local now = GetTime();
	PruneState(now);
	while recentXPChecks[1] and now - recentXPChecks[1].at >= NAME_KILL_WINDOW do
		table.remove(recentXPChecks, 1);
	end
	local aliveAt;
	if guid then
		if creditedKills[guid] and now - creditedKills[guid] < KILL_DEDUPE_WINDOW then
			return false;
		end
		creditedKills[guid] = now;
		-- A credited corpse never credits from loot again.
		lootedCorpses[guid] = now;
		local engaged = engagedUnits[guid];
		engagedUnits[guid] = nil;
		pendingDeadUnits[guid] = nil;
		aliveAt = engaged and engaged.at;
	else
		local previous = creditedCreatureAt[creatureID];
		if previous and now - previous < blindSource.match and (not encounterStart or previous >= encounterStart) then
			return false;
		end
		blindCredits[creatureID] = blindCredits[creatureID] or {};
		local credit = { at = now, match = blindSource.match, window = blindSource.window, xpAt = xpAt };
		table.insert(blindCredits[creatureID], credit);
		if soloFight then soloFight.bossToken = credit; end
	end
	local ctx = Resolvers.BuildKillCombatContext(UnitGUID("player"), nil, guid, nil, creatureID);
	-- A confirmed trivial victim cannot consume another same-name kill's XP.
	local criterion = AchievementsData and AchievementsData.criteria[XP_KILL_CRITERION];
	local trivial = ctx and ctx.targetFacts and ctx.targetFacts.isTrivial;
	if trivial == nil and criterion and ctx and not IsSecret(ctx.targetLevel) and ctx.targetLevel
		and not Resolvers.EvaluateCriteriaModifier(criterion, ctx) then
		local ok, grey = pcall(Resolvers.IsGreyVictim, guid);
		trivial = ok and grey;
	end
	local token = guid and TakeBlindCredit(creatureID, now, aliveAt, trivial);
	local lootXP = fromLoot and criterion and not trivial and TakeLootXP(creatureID, aliveAt, token);
	-- Only the corpse consuming this encounter's own credit can confirm its XP.
	if fromLoot and soloFight and soloFight.bossName then
		if token and token == soloFight.bossToken and not trivial then
			soloFight.lootAt = now;
		else
			soloFight = nil;
		end
	end
	if token then return false; end
	creditedCreatureAt[creatureID] = now;
	if xpAt or lootXP then ctx.killGrantedXP = true; end
	if criterion and not trivial and not xpAt and not lootXP and Resolvers.CriteriaAttemptActive(criterion) then
		local check = { at = now, id = creatureID, eligible = Resolvers.EvaluateCriteriaModifier(criterion, ctx) };
		table.insert(recentXPChecks, check);
		if soloFight and (soloFight.bossToken or (guid and soloFight.guid == guid)) then soloFight.check = check; end
	end
	local refreshTypes;
	Resolvers.RecordCriteriaStart(CRITERIA_START_EVENT.KILL_NPC, creatureID);
	if Resolvers.RecordCombatCriteriaAsset(CRITERIA_TYPE.KILL_NPC, creatureID, 1) then
		refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.KILL_NPC);
	end
	if Resolvers.RecordCriteriaEvent(CRITERIA_TYPE.KILL_NPC, creatureID, ctx) then
		refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.KILL_NPC);
	end
	if Resolvers.RecordCriteriaEvent(CRITERIA_TYPE.KILL_ANY_NPC, 0, ctx) then
		refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.KILL_ANY_NPC);
	end
	ScheduleRefresh(refreshTypes, "forever-kill");
	return true;
end

local function CreatureGUIDForUnit(unit)
	if not unit or not UnitExists(unit) then
		return nil;
	end
	local guid = UnitGUID(unit);
	if IsSecret(guid) or not guid then
		return nil;
	end
	local creatureID = Resolvers.GetCreatureIDFromGUID(guid);
	if not creatureID or creatureID == 0 then
		return nil, nil, guid;
	end
	return guid, creatureID;
end

local function PlayerInCombatRecently()
	return UnitAffectingCombat("player") or (GetTime() - lastCombatEndedAt) < COMBAT_GRACE;
end

local function Readable(value)
	return not IsSecret(value) and value;
end

local function UnitTargetsPlayerGroup(unit)
	local targetUnit = unit .. "target";
	if not UnitExists(targetUnit) then
		return false;
	end
	return Readable(UnitIsUnit(targetUnit, "player")) or Readable(UnitIsUnit(targetUnit, "pet")) or Readable(UnitInParty(targetUnit)) or Readable(UnitInRaid(targetUnit));
end

local function RememberPlayerUnit(unit, guid)
	local name = UnitName(unit);
	if not IsSecret(name) and name and Readable(UnitCanAttack("player", unit)) then
		local fullName = Private.UnitFullName(unit);
		if fullName and fullName ~= name then
			playerGUIDByName[fullName] = guid;
		end
		-- A missing surname must not turn a first name into an exact match.
		local known = playerGUIDByFirstName[name];
		playerGUIDByFirstName[name] = (known == nil or known == guid) and guid or false;
		Resolvers.CacheTargetFacts(guid, unit, nil, nil);
	end
end

local function CheckTap(unit, guid)
	local denied = UnitIsTapDenied(unit);
	if IsSecret(denied) or denied then
		tapDeniedUnits[guid] = GetTime();
		-- A denied corpse can lose its tap flag before the loot window opens.
		if not IsSecret(denied) and Readable(UnitIsDead(unit)) then
			lootedCorpses[guid] = tapDeniedUnits[guid];
		end
		engagedUnits[guid], pendingDeadUnits[guid] = nil, nil;
		return false;
	end
	tapDeniedUnits[guid] = nil;
	return true;
end

local function InspectUnit(unit)
	if unit == "target" and soloFight then ObserveSoloTarget(); end
	local guid, creatureID, playerGUID = CreatureGUIDForUnit(unit);
	if not guid then
		if playerGUID and UnitIsPlayer(unit) then
			RememberPlayerUnit(unit, playerGUID);
		end
		return false;
	end
	local now = GetTime();
	if not CheckTap(unit, guid) then return false; end
	local dead = UnitIsDead(unit);
	if IsSecret(dead) then return false; end
	if dead then
		if creditedKills[guid] then
			return false;
		end
		if engagedUnits[guid] and now - engagedUnits[guid].at <= ENGAGED_WINDOW then
			return CreditCreatureKill(guid, creatureID);
		end
		local hostile = UnitCanAttack("player", unit) or UnitIsEnemy("player", unit);
		if hostile and PlayerInCombatRecently() then
			pendingDeadUnits[guid] = { creatureID = creatureID, at = now };
		end
		return false;
	end

	local name = UnitName(unit);
	if not IsSecret(name) and name then
		creatureIDByName[name] = creatureID;
	end
	if not UnitCanAttack("player", unit) then
		return false;
	end
	if UnitAffectingCombat(unit) and (UnitTargetsPlayerGroup(unit) or (UnitAffectingCombat("player") and Readable(UnitIsUnit(unit, "target")))) then
		engagedUnits[guid] = { creatureID = creatureID, at = now };
	end
	-- Forever can hide combat details from the pull until only a loot GUID remains.
	Resolvers.CacheTargetFacts(guid, unit, nil, creatureID);
	return false;
end

local function InspectUnitSafe(unit)
	local ok, result = pcall(InspectUnit, unit);
	return ok and result or false;
end

local function HandleUnitDied(guid)
	if IsSecret(guid) or type(guid) ~= "string" or creditedKills[guid] then
		return false;
	end
	local creatureID = Resolvers.GetCreatureIDFromGUID(guid);
	if not creatureID or creatureID == 0 then
		return false;
	end
	if soloFight then soloFight.startXP = nil; end
	local unit = UnitTokenFromGUID and UnitTokenFromGUID(guid);
	if not IsSecret(unit) and unit and UnitExists(unit) then
		return InspectUnitSafe(unit);
	end
	local engaged = engagedUnits[guid];
	if engaged and (GetTime() - engaged.at) <= ENGAGED_WINDOW then
		return CreditCreatureKill(guid, engaged.creatureID);
	end
	return false;
end

local function RecordEncounterUnits(id, name, success, encounterUnitStatus)
	-- A new pull can kill the same boss again while the old corpse is still remembered.
	local started = activeEncounter and not IsSecret(id) and id == activeEncounter.id and activeEncounter.at;
	activeEncounter = nil;
	if IsSecret(success) or (success ~= 1 and success ~= true) or IsSecret(encounterUnitStatus) or type(encounterUnitStatus) ~= "table" then
		soloFight = nil;
		return false;
	end
	if soloFight then
		if soloFight.bossName or #encounterUnitStatus ~= 1 or IsSecret(name) or type(name) ~= "string" or name == "" then
			soloFight = nil;
		else
			soloFight.bossName = name;
		end
	end
	local recorded = false;
	for _, status in ipairs(encounterUnitStatus) do
		local readable = not IsSecret(status) and type(status) == "table";
		local creatureID = readable and status.creatureID;
		local health = readable and status.remainingHealthPercent;
		local dead = not IsSecret(health) and tonumber(health) == 0;
		if dead and not IsSecret(creatureID) and creatureID and tonumber(creatureID) and tonumber(creatureID) > 0 then
			recorded = CreditCreatureKill(nil, tonumber(creatureID), BLIND_ENCOUNTER, nil, nil, started) or recorded;
		end
	end
	if not recorded then soloFight = nil; end
	return recorded;
end

local function NoteGatherCast(unit, castGUID, spellID, succeeded)
	local kind = IsSecret(spellID) and "secret" or GATHER_LOOT_SPELLS[tonumber(spellID) or 0];
	if (not IsSecret(unit) and unit and unit ~= "player") or not kind then
		return;
	end
	castGUID = Readable(castGUID) or nil;
	local expires = GetTime() + (succeeded and GATHER_LOOT_WINDOW or GATHER_CAST_WINDOW);
	local cast = gatherCast;
	-- A known gather cast keeps its SENT/START window when SUCCEEDED comes.
	if cast and kind ~= "secret" and kind == cast.kind and castGUID == cast.castGUID and (castGUID or not cast.looted) then
		cast.succeeded = cast.succeeded or succeeded;
		cast.expires = math.max(cast.expires, expires);
		return;
	end
	if cast and cast.looted and castGUID and castGUID == cast.castGUID then
		return;
	end
	-- A live mark whose window has not opened stays behind the new mark until that cast succeeds.
	local live = cast and not cast.looted and GetTime() <= cast.expires and cast;
	local carried = cast and not cast.succeeded and cast.previous;
	local previous = (carried and not carried.looted and GetTime() <= carried.expires and carried) or live or nil;
	if previous then
		previous.previous = nil;
	end
	gatherCast = { castGUID = castGUID, expires = expires, succeeded = succeeded, kind = kind, previous = previous };
end

local function EndGatherCast(castGUID)
	if not gatherCast or IsSecret(castGUID) or not castGUID then
		return;
	end
	local previous = gatherCast.previous;
	if not gatherCast.succeeded and castGUID == gatherCast.castGUID then
		gatherCast = previous;
	elseif previous and not previous.succeeded and castGUID == previous.castGUID then
		gatherCast.previous = nil;
	end
end

local function IsGatherLootWindow()
	local cast = gatherCast;
	local kind = cast and cast.kind;
	local previous = cast and not cast.succeeded and cast.previous;
	if previous and not previous.looted and GetTime() <= previous.expires then
		-- The window may be either cast's; the stricter kind wins.
		kind = (kind == true or previous.kind == true) or ((kind == "secret" or previous.kind == "secret") and "secret" or "pocket");
		cast = previous;
	end
	if not gatherLootWindow and cast and not cast.looted and GetTime() <= cast.expires then
		cast.looted = true;
		gatherLootWindow = kind;
	end
	return gatherLootWindow;
end

local function RecordLootSources(event)
	if not GetNumLootItems or not GetLootSourceInfo then
		return false;
	end
	local gathering = IsGatherLootWindow();
	if gathering or (soloFight and not (soloFight.line and soloFight.ended)) then soloFight = nil; end
	local creditable = gathering ~= true and gathering ~= "secret";
	local recorded = false;
	local slots = GetNumLootItems();
	if IsSecret(slots) or type(slots) ~= "number" then soloFight = nil; return false; end
	if soloFight then
		if slots ~= 0 then
			soloFight.sawSlots = true;
		elseif event == "LOOT_READY" then
			soloFight.emptyReady = true;
		elseif soloFight.emptyReady then
			soloFight.emptyAt = GetTime();
		end
	end
	for slot = 1, slots do
		local ok, sources = pcall(function()
			return { GetLootSourceInfo(slot) };
		end);
		if soloFight and (not ok or IsSecret(sources[1])) then
			soloFight = nil;
		elseif soloFight and not sources[1] then
			-- Auto-loot can clear an individual slot between READY and OPENED.
			local readable, kind = pcall(GetLootSlotType, slot);
			if not readable or IsSecret(kind) or not LOOT_SLOT_NONE or kind ~= LOOT_SLOT_NONE then soloFight = nil; end
		end
		if ok then
			for index = 1, #sources, 2 do
				local guid = sources[index];
				if soloFight then
					if IsSecret(guid) or type(guid) ~= "string" or (soloFight.guid and soloFight.guid ~= guid)
						or (not soloFight.guid and (creditedKills[guid] or lootedCorpses[guid])) then
						soloFight = nil;
					else
						soloFight.guid = guid;
					end
				end
				if not IsSecret(guid) and type(guid) == "string" then
					local creatureID = Resolvers.GetCreatureIDFromGUID(guid);
					if creatureID and creatureID ~= 0 then
						local unit = UnitTokenFromGUID and UnitTokenFromGUID(guid);
						local seen = not IsSecret(unit) and unit and UnitExists(unit);
						local dead = seen and UnitIsDead(unit);
						if seen then
							if soloFight and soloFight.name then
								local name = UnitName(unit);
								local trivial = UnitIsTrivial and UnitIsTrivial(unit);
								if not IsSecret(name) and name and name ~= soloFight.name then
									soloFight = nil;
								elseif not IsSecret(trivial) and trivial == true then
									-- A hidden elite may grant XP even when the flag says it is trivial.
									if soloFight.bossName or not IsSecret(name) or not IsSecret(UnitGUID(unit)) then
										soloFight = nil;
									else
										soloFight.trivial = true;
									end
								end
							end
							if not CheckTap(unit, guid) or IsSecret(dead) or not dead then soloFight = nil; end
						end
						-- Pick-pocket victims are alive; a corpse looted once never credits from loot again.
						if gathering == true or (not IsSecret(dead) and (dead or (not seen and gathering ~= "pocket"))) then
							if creditable and not tapDeniedUnits[guid] and not creditedKills[guid] and not lootedCorpses[guid] then
								recorded = CreditCreatureKill(guid, creatureID, nil, true) or recorded;
							end
							lootedCorpses[guid] = GetTime();
						end
					end
				end
			end
		end
	end
	return recorded;
end

local function BuildMessagePatterns(globalNames)
	local patterns = {};
	for _, globalName in ipairs(globalNames) do
		local pattern, roles = Resolvers.BuildChatFormatPattern(_G[globalName], { [1] = "victim", [2] = "amount" });
		if pattern then
			patterns[#patterns + 1] = { pattern = pattern, roles = roles };
		end
	end
	return patterns;
end

local XP_GAIN_GLOBALS = {
	"COMBATLOG_XPGAIN_FIRSTPERSON",
	"COMBATLOG_XPGAIN_FIRSTPERSON_GROUP",
	"COMBATLOG_XPGAIN_FIRSTPERSON_RAID",
	"COMBATLOG_XPGAIN_EXHAUSTION1",
	"COMBATLOG_XPGAIN_EXHAUSTION1_GROUP",
	"COMBATLOG_XPGAIN_EXHAUSTION1_RAID",
	"COMBATLOG_XPGAIN_EXHAUSTION2",
	"COMBATLOG_XPGAIN_EXHAUSTION2_GROUP",
	"COMBATLOG_XPGAIN_EXHAUSTION2_RAID",
	"COMBATLOG_XPGAIN_EXHAUSTION4",
	"COMBATLOG_XPGAIN_EXHAUSTION4_GROUP",
	"COMBATLOG_XPGAIN_EXHAUSTION4_RAID",
	"COMBATLOG_XPGAIN_EXHAUSTION5",
	"COMBATLOG_XPGAIN_EXHAUSTION5_GROUP",
	"COMBATLOG_XPGAIN_EXHAUSTION5_RAID",
};

local HONOR_GAIN_GLOBALS = {
	"COMBATLOG_HONORGAIN",
	"COMBATLOG_HONORGAIN_NO_RANK",
	"COMBATLOG_HONORGAIN_EXHAUSTION1",
	"COMBATLOG_HONORGAIN_NO_RANK_EXHAUSTION1",
};

local function MatchVictimName(message, patterns)
	if IsSecret(message) or type(message) ~= "string" then
		return nil;
	end
	for _, entry in ipairs(patterns) do
		local match = Resolvers.ReadPatternCaptures(entry.roles, string.match(message, entry.pattern));
		if match.victim and match.victim ~= "" then
			return match.victim, tonumber(match.amount);
		end
	end
	return nil;
end

local function GetDataCreatureIDByName()
	if dataCreatureIDByName then
		return dataCreatureIDByName;
	end
	dataCreatureIDByName = {};
	if not Resolvers.IsEnglishClientLocale() then
		return dataCreatureIDByName;
	end
	for _, criteria in ipairs(Resolvers.GetRecordableCriteriaByType(CRITERIA_TYPE.KILL_NPC)) do
		local creatureID = tonumber(criteria.asset) or 0;
		local name = creatureID ~= 0 and Achievements.GetClientLocaleText and Achievements.GetClientLocaleText("creatures", creatureID, "name");
		if type(name) == "string" and name ~= "" then
			dataCreatureIDByName[name] = creatureID;
		end
	end
	return dataCreatureIDByName;
end

local function CreditConfirmedKill(creatureID, xpAt)
	local now = GetTime();
	local confirmedGUID, confirmedAt;
	for guid, pending in pairs(pendingDeadUnits) do
		if pending.creatureID == creatureID and now - pending.at <= PENDING_DEAD_WINDOW and (not confirmedAt or pending.at > confirmedAt) then
			confirmedGUID, confirmedAt = guid, pending.at;
		end
	end
	-- The corpse or unit may have counted before its positive XP line arrived.
	if xpAt and not confirmedGUID then
		for index, check in ipairs(recentXPChecks) do
			if not check.lootAt and check.id == creatureID and now - check.at < NAME_KILL_WINDOW then
				table.remove(recentXPChecks, index);
				if not check.eligible and Resolvers.IncrementCriteriaProgress(XP_KILL_CRITERION, 1) then
					ScheduleRefresh(Resolvers.MarkCriteriaRefreshType(nil, CRITERIA_TYPE.KILL_ANY_NPC), "forever-kill-xp");
					return true;
				end
				return false;
			end
		end
	end
	local credited = CreditCreatureKill(confirmedGUID, creatureID, BLIND_XP_LINE, nil, xpAt);
	if not credited and xpAt then
		-- An extra XP line alone may be a duplicate. Only a distinct looted corpse can claim it.
		table.insert(recentXPChecks, { at = now, id = creatureID, lootAt = xpAt });
	end
	return credited;
end

local function RecordXPGainKill(message)
	xpGainPatterns = xpGainPatterns or BuildMessagePatterns(XP_GAIN_GLOBALS);
	local name, amount = MatchVictimName(message, xpGainPatterns);
	local creatureID = name and (creatureIDByName[name] or GetDataCreatureIDByName()[name]);
	if not creatureID and name and amount and amount > 0 then
		UnassignedXP(name, amount);
	else
		soloFight = nil;
	end
	if not creatureID then return false; end
	local xpAt = amount and amount > 0 and GetTime();
	local function confirm()
		if not pendingXP[confirm] then return; end
		pendingXP[confirm] = nil;
		pcall(CreditConfirmedKill, creatureID, xpAt);
	end
	pendingXP[confirm] = xpAt and creatureID or true;
	C_Timer.After(1, confirm);
	return true;
end

local function RecordHonorGainKill(message)
	honorGainPatterns = honorGainPatterns or BuildMessagePatterns(HONOR_GAIN_GLOBALS);
	local name = MatchVictimName(message, honorGainPatterns);
	if not name then
		return false;
	end
	name = Private.NormaliseForeverName(name) or name;
	local ctx = Resolvers.BuildKillCombatContext(UnitGUID("player"), nil, playerGUIDByName[name] or playerGUIDByFirstName[name] or nil, nil, nil);
	ctx.targetIsPlayer = true;
	ctx.targetIsEnemy = true;
	local refreshTypes;
	Resolvers.RecordCriteriaStart(CRITERIA_START_EVENT.KILL_PLAYER, 0);
	if Resolvers.RecordCriteriaEvent(CRITERIA_TYPE.HONORABLE_KILL, 0, ctx) then
		refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.HONORABLE_KILL);
	end
	refreshTypes = Resolvers.RecordKillInPlayerArea(refreshTypes, ctx);
	if Resolvers.RecordCriteriaEvent(CRITERIA_TYPE.KILL_PLAYER_NO_HONOR_CHECK, 0, ctx) then
		refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.KILL_PLAYER_NO_HONOR_CHECK);
	end
	ScheduleRefresh(refreshTypes, "forever-honor");
	return refreshTypes ~= nil;
end

local baseRecordPlayerSpellcast = Achievements.RecordPlayerSpellcast;
Achievements.RecordPlayerSpellcast = function(unit, castGUID, spellID)
	local handled = baseRecordPlayerSpellcast and baseRecordPlayerSpellcast(unit, castGUID, spellID) or false;
	NoteGatherCast(unit, castGUID, spellID, true);
	if IsSecret(unit) or IsSecret(spellID) or (unit and unit ~= "player") then
		return handled;
	end
	spellID = tonumber(spellID) or 0;
	if spellID == 0 then
		return handled;
	end

	Resolvers.RecordCriteriaStart(CRITERIA_START_EVENT.CAST_SPELL, spellID);
	Resolvers.RecordCriteriaFail(CRITERIA_FAIL_EVENT.CAST_SPELL, spellID);
	local refreshTypes;
	if Resolvers.RecordCombatCriteriaAsset(CRITERIA_TYPE.CAST_SPELL, spellID, 1, 0.05) then
		refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.CAST_SPELL);
	end
	local targetGUID = UnitGUID("target");
	if IsSecret(targetGUID) then
		targetGUID = nil;
	end
	local ctx = Resolvers.BuildKillCombatContext(UnitGUID("player"), nil, targetGUID, nil, Resolvers.GetCreatureIDFromGUID(targetGUID));
	if Resolvers.RecordCriteriaEvent(CRITERIA_TYPE.CAST_SPELL, spellID, ctx, "cast-" .. tostring(spellID)) then
		refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.CAST_SPELL);
	end
	if targetGUID and Resolvers.RecordCriteriaEvent(CRITERIA_TYPE.LAND_TARGETED_SPELL, spellID, ctx) then
		refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.LAND_TARGETED_SPELL);
	end
	ScheduleRefresh(refreshTypes, "forever-cast");
	return handled or refreshTypes ~= nil;
end;

local function GetIncomingAuraAssets()
	if incomingAuraAssets then
		return incomingAuraAssets;
	end
	incomingAuraAssets = {};
	for _, criteria in ipairs(Resolvers.GetRecordableCriteriaByType(CRITERIA_TYPE.HAVE_SPELL_CAST_ON_YOU)) do
		local spellID = tonumber(criteria.asset) or 0;
		if spellID ~= 0 then
			incomingAuraAssets[spellID] = true;
		end
	end
	return incomingAuraAssets;
end

local baseRecordPlayerAuraCriteria = Achievements.RecordPlayerAuraCriteria;
Achievements.RecordPlayerAuraCriteria = function(unit)
	local handled = baseRecordPlayerAuraCriteria and baseRecordPlayerAuraCriteria(unit) or false;
	if IsSecret(unit) or (unit and unit ~= "player") then
		return handled;
	end
	local assets = GetIncomingAuraAssets();
	if next(assets) == nil then
		return handled;
	end
	local auraSpellIDs = Resolvers.GetPlayerAuraSnapshot().spellIDs or {};
	local refreshTypes;
	for spellID in pairs(assets) do
		local hasAura = auraSpellIDs[spellID] == true;
		if hasAura and not knownIncomingAuras[spellID] then
			Resolvers.RecordCriteriaStart(CRITERIA_START_EVENT.HAVE_SPELL_CAST_ON_YOU, spellID);
			Resolvers.RecordCriteriaFail(CRITERIA_FAIL_EVENT.HAVE_SPELL_CAST_ON_YOU, spellID);
			if Resolvers.RecordCombatCriteriaAsset(CRITERIA_TYPE.HAVE_SPELL_CAST_ON_YOU, spellID, 1, 0.2) then
				refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.HAVE_SPELL_CAST_ON_YOU);
			end
			local ctx = Resolvers.BuildKillCombatContext(nil, nil, UnitGUID("player"), nil, nil);
			ctx.targetIsPlayer = true;
			if Resolvers.RecordCriteriaEvent(CRITERIA_TYPE.HAVE_SPELL_CAST_ON_YOU, spellID, ctx, "incoming-" .. tostring(spellID)) then
				refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.HAVE_SPELL_CAST_ON_YOU);
			end
		end
		knownIncomingAuras[spellID] = hasAura;
	end
	ScheduleRefresh(refreshTypes, "forever-incoming-aura");
	return handled or refreshTypes ~= nil;
end;

local lastRecapTimestamp;
local function ApplyDeathRecap(deathTime)
	if not C_DeathRecap or not C_DeathRecap.HasRecapEvents or not C_DeathRecap.GetRecapEvents then
		return false;
	end
	local ok, hasEvents = pcall(C_DeathRecap.HasRecapEvents);
	if not ok or IsSecret(hasEvents) or hasEvents ~= true then return false; end
	local okEvents, events = pcall(C_DeathRecap.GetRecapEvents);
	if not okEvents or IsSecret(events) or type(events) ~= "table" then return false; end
	local killingBlow = events[1];
	if IsSecret(killingBlow) or type(killingBlow) ~= "table" then return false; end
	local timestamp = killingBlow.timestamp;
	if IsSecret(timestamp) or type(timestamp) ~= "number" or timestamp == lastRecapTimestamp
		or math.abs(deathTime - timestamp) > RECAP_MAX_AGE then
		return false;
	end

	local eventName = killingBlow.event;
	if IsSecret(eventName) then return false; end
	if eventName == "ENVIRONMENTAL_DAMAGE" then
		if not Resolvers.RecordEnvironmentalDamage(killingBlow.environmentalType) then return false; end
	else
		local sourceGUID = killingBlow.sourceGUID;
		if IsSecret(sourceGUID) or type(sourceGUID) ~= "string" then return false; end
		if string.find(sourceGUID, "^Player%-") then
			Private.state = Private.state or {};
			Private.state.lastPlayerDamagePlayer = {
				at = Resolvers.GetNow(),
				sourceGUID = sourceGUID,
				destGUID = Readable(UnitGUID("player")) or nil,
				sourceIsEnemy = true,
			};
		elseif not Resolvers.RecordRecentPlayerDamageSource(sourceGUID, nil) then
			return false;
		end
	end
	lastRecapTimestamp = timestamp;
	return true;
end

local baseRecordPlayerDeath = Achievements.RecordPlayerDeath;
Achievements.RecordPlayerDeath = function()
	if pendingDeath then
		return false;
	end
	local instanceInfo = { GetInstanceInfo() };
	local deathTime = GetServerTime();
	local attempt = 0;
	local function finish(checkRecap)
		pendingDeath = nil;
		if checkRecap then ApplyDeathRecap(deathTime); end
		return baseRecordPlayerDeath(instanceInfo);
	end
	pendingDeath = finish;
	local function try()
		if pendingDeath ~= finish then return; end
		attempt = attempt + 1;
		local dead = UnitIsDeadOrGhost("player");
		if ApplyDeathRecap(deathTime) or attempt >= RECAP_ATTEMPTS or (not IsSecret(dead) and dead == false) then
			finish();
		else
			C_Timer.After(RECAP_RETRY_DELAY, try);
		end
	end
	try();
	return true;
end;

function Achievements.FinishPendingPlayerDeath()
	if pendingDeath then pendingDeath(true); end
end

local METER_CRITERIA_BY_TYPE;
local function GetMeterCriteriaByType()
	if METER_CRITERIA_BY_TYPE then
		return METER_CRITERIA_BY_TYPE;
	end
	METER_CRITERIA_BY_TYPE = {};
	if Enum and Enum.DamageMeterType then
		METER_CRITERIA_BY_TYPE[Enum.DamageMeterType.DamageDone] = CRITERIA_TYPE.DAMAGE_DEALT;
		METER_CRITERIA_BY_TYPE[Enum.DamageMeterType.HealingDone] = CRITERIA_TYPE.HEALING_DONE;
		METER_CRITERIA_BY_TYPE[Enum.DamageMeterType.DamageTaken] = CRITERIA_TYPE.TOTAL_DAMAGE_TAKEN;
	end
	return METER_CRITERIA_BY_TYPE;
end

local function ReadMeterSession(sessionID, meterType)
	local criteriaType = GetMeterCriteriaByType()[meterType];
	if not criteriaType or not C_DamageMeter or not C_DamageMeter.GetCombatSessionFromID then
		return true;
	end
	local ok, session = pcall(C_DamageMeter.GetCombatSessionFromID, sessionID, meterType);
	if not ok or type(session) ~= "table" or type(session.combatSources) ~= "table" then
		return true;
	end
	for _, source in ipairs(session.combatSources) do
		if type(source) == "table" and source.isLocalPlayer == true then
			local total = source.totalAmount;
			if IsSecret(total) then
				return false;
			end
			total = tonumber(total) or 0;
			local totals = meterTotals[sessionID] or {};
			meterTotals[sessionID] = totals;
			totals.at = GetTime();
			local delta = total - (totals[meterType] or 0);
			if delta > 0 then
				totals[meterType] = total;
				if Resolvers.RecordCriteriaProgress(criteriaType, 0, delta, {}, nil) then
					Resolvers.ScheduleCriteriaTypesRefresh(Resolvers.MarkCriteriaRefreshType(nil, criteriaType), true, 0.75, "forever-damage-meter");
				end
			end
			return true;
		end
	end
	return true;
end

local function HandleMeterSessionUpdate(meterType, sessionID)
	if IsSecret(meterType) or IsSecret(sessionID) or not sessionID or sessionID == 0 or not GetMeterCriteriaByType()[meterType] then
		return;
	end
	if UnitAffectingCombat("player") or not ReadMeterSession(sessionID, meterType) then
		pendingMeterSessions[sessionID] = pendingMeterSessions[sessionID] or {};
		pendingMeterSessions[sessionID][meterType] = true;
	end
end

local function FlushPendingMeterSessions()
	if UnitAffectingCombat("player") then
		return;
	end
	for sessionID, meterTypes in pairs(pendingMeterSessions) do
		for meterType in pairs(meterTypes) do
			if ReadMeterSession(sessionID, meterType) then
				meterTypes[meterType] = nil;
			end
		end
		if next(meterTypes) == nil then
			pendingMeterSessions[sessionID] = nil;
		end
	end
end

local function RecordPlayerCombatText(unit, action, amount)
	if unit ~= "player" or IsSecret(action) or IsSecret(amount) then
		return false;
	end
	amount = tonumber(amount) or 0;
	if amount <= 0 then
		return false;
	end
	local characterName = Resolvers.GetProgressCharacterName();
	local refreshTypes;
	if action == "WOUND" then
		if Resolvers.SetCriteriaAssetProgressMax(CRITERIA_TYPE.MOST_DAMAGE_TAKEN_IN_SINGLE_HIT, 0, amount, characterName) then
			refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.MOST_DAMAGE_TAKEN_IN_SINGLE_HIT);
		end
	elseif action == "HEAL" then
		if Resolvers.RecordCriteriaProgress(CRITERIA_TYPE.TOTAL_HEALING_RECEIVED, 0, amount, {}, nil) then
			refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.TOTAL_HEALING_RECEIVED);
		end
		if Resolvers.SetCriteriaAssetProgressMax(CRITERIA_TYPE.LARGEST_HEAL_RECEIVED, 0, amount, characterName) then
			refreshTypes = Resolvers.MarkCriteriaRefreshType(refreshTypes, CRITERIA_TYPE.LARGEST_HEAL_RECEIVED);
		end
	end
	if refreshTypes then
		Resolvers.ScheduleCriteriaTypesRefresh(refreshTypes, true, 0.75, "forever-combat-text");
	end
	return refreshTypes ~= nil;
end

local eventFrame = CreateFrame("Frame");

local function RegisterEventSafe(event)
	return pcall(eventFrame.RegisterEvent, eventFrame, event);
end

RegisterEventSafe("ENCOUNTER_START");
RegisterEventSafe("ENCOUNTER_END");
RegisterEventSafe("CRITERIA_EARNED");
RegisterEventSafe("ACHIEVEMENT_EARNED");
RegisterEventSafe("PLAYER_TARGET_CHANGED");
RegisterEventSafe("PLAYER_FOCUS_CHANGED");
RegisterEventSafe("UPDATE_MOUSEOVER_UNIT");
RegisterEventSafe("NAME_PLATE_UNIT_ADDED");
RegisterEventSafe("UNIT_DIED");
RegisterEventSafe("LOOT_READY");
RegisterEventSafe("LOOT_OPENED");
RegisterEventSafe("LOOT_CLOSED");
RegisterEventSafe("CHAT_MSG_COMBAT_XP_GAIN");
RegisterEventSafe("PLAYER_XP_UPDATE");
RegisterEventSafe("CHAT_MSG_COMBAT_HONOR_GAIN");
RegisterEventSafe("PLAYER_REGEN_ENABLED");
RegisterEventSafe("PLAYER_REGEN_DISABLED");
local resetFight = {
	PLAYER_ENTERING_WORLD = true, PLAYER_DEAD = true, GROUP_ROSTER_UPDATE = true, PLAYER_LEVEL_UP = true,
	QUEST_TURNED_IN = true, QUEST_COMPLETE = true,
	ZONE_CHANGED = true, ZONE_CHANGED_NEW_AREA = true, ZONE_CHANGED_INDOORS = true,
};
for event in pairs(resetFight) do RegisterEventSafe(event); end
RegisterEventSafe("DAMAGE_METER_COMBAT_SESSION_UPDATED");
RegisterEventSafe("DAMAGE_METER_RESET");
RegisterEventSafe("ADDON_LOADED");
RegisterEventSafe("PLAYER_LOGOUT");
pcall(eventFrame.RegisterUnitEvent, eventFrame, "UNIT_COMBAT", "player");
pcall(eventFrame.RegisterUnitEvent, eventFrame, "UNIT_SPELLCAST_SENT", "player");
pcall(eventFrame.RegisterUnitEvent, eventFrame, "UNIT_SPELLCAST_START", "player");
pcall(eventFrame.RegisterUnitEvent, eventFrame, "UNIT_SPELLCAST_FAILED", "player");
pcall(eventFrame.RegisterUnitEvent, eventFrame, "UNIT_SPELLCAST_FAILED_QUIET", "player");
pcall(eventFrame.RegisterUnitEvent, eventFrame, "UNIT_SPELLCAST_INTERRUPTED", "player");
pcall(eventFrame.RegisterUnitEvent, eventFrame, "UNIT_HEALTH", "target", "focus");
pcall(eventFrame.RegisterUnitEvent, eventFrame, "UNIT_FLAGS", "target", "focus");
pcall(eventFrame.RegisterUnitEvent, eventFrame, "UNIT_TARGET", "target", "focus");

local function IsWatchedUnit(unit)
	return unit == "target" or unit == "focus" or unit == "mouseover" or (type(unit) == "string" and string.sub(unit, 1, 9) == "nameplate");
end

eventFrame:SetScript("OnEvent", function(_, event, arg1, arg2, arg3, arg4, arg5, arg6)
	if event == "UNIT_HEALTH" or event == "UNIT_FLAGS" or event == "NAME_PLATE_UNIT_ADDED" then
		if IsWatchedUnit(arg1) then
			InspectUnitSafe(arg1);
		end
	elseif event == "UNIT_TARGET" then
		if arg1 == "target" or arg1 == "focus" then
			InspectUnitSafe(arg1 .. "target");
		end
	elseif event == "PLAYER_TARGET_CHANGED" then
		InspectUnitSafe("target");
	elseif event == "PLAYER_FOCUS_CHANGED" then
		InspectUnitSafe("focus");
	elseif event == "UPDATE_MOUSEOVER_UNIT" then
		InspectUnitSafe("mouseover");
	elseif event == "UNIT_DIED" then
		pcall(HandleUnitDied, arg1);
	elseif event == "UNIT_COMBAT" then
		pcall(RecordPlayerCombatText, arg1, arg2, arg4);
	elseif event == "CRITERIA_EARNED" or event == "ACHIEVEMENT_EARNED" then
		if not IsSecret(arg1) and Resolvers.UpdateNativeExploration(arg1) then
			Resolvers.ScheduleCriteriaTypesRefresh(CRITERIA_TYPE.REVEAL_WORLD_MAP_OVERLAY, true, 0.15, event);
		end
	elseif event == "ENCOUNTER_START" then
		activeEncounter = not IsSecret(arg1) and type(arg1) == "number" and arg1 > 0
			and { id = arg1, at = GetTime(), mapID = EncounterMap() } or nil;
	elseif event == "ENCOUNTER_END" then
		pcall(RecordEncounterUnits, arg1, arg2, arg5, arg6);
	elseif event == "LOOT_READY" or event == "LOOT_OPENED" then
		if not pcall(RecordLootSources, event) then soloFight = nil; end
	elseif event == "LOOT_CLOSED" then
		gatherLootWindow = false;
		pcall(ConfirmSoloLoot);
	elseif event == "UNIT_SPELLCAST_SENT" then
		NoteGatherCast(arg1, arg3, arg4, false);
	elseif event == "UNIT_SPELLCAST_START" then
		NoteGatherCast(arg1, arg2, arg3, false);
	elseif event == "UNIT_SPELLCAST_FAILED" or event == "UNIT_SPELLCAST_FAILED_QUIET" or event == "UNIT_SPELLCAST_INTERRUPTED" then
		EndGatherCast(arg2);
	elseif event == "PLAYER_XP_UPDATE" then
		ObserveSoloXP();
	elseif event == "CHAT_MSG_COMBAT_XP_GAIN" then
		pcall(RecordXPGainKill, arg1);
	elseif event == "CHAT_MSG_COMBAT_HONOR_GAIN" then
		pcall(RecordHonorGainKill, arg1);
	elseif event == "PLAYER_REGEN_DISABLED" then
		pcall(BeginSoloFight);
	elseif resetFight[event] then
		soloFight = nil;
		-- An outdoor creature and a dungeon creature can share a name.
		if event == "PLAYER_ENTERING_WORLD" then creatureIDByName, activeEncounter = {}, ResumeEncounter(arg2); end
	elseif event == "PLAYER_REGEN_ENABLED" then
		lastCombatEndedAt = GetTime();
		if soloFight then soloFight.ended = lastCombatEndedAt; end
		C_Timer.After(1, FlushPendingMeterSessions);
	elseif event == "DAMAGE_METER_COMBAT_SESSION_UPDATED" then
		pcall(HandleMeterSessionUpdate, arg1, arg2);
	elseif event == "DAMAGE_METER_RESET" then
		meterTotals = {};
		pendingMeterSessions = {};
	elseif event == "ADDON_LOADED" then
		if arg1 == "Achievements" then
			pcall(RestoreKillCredit);
		end
	elseif event == "PLAYER_LOGOUT" then
		soloFight = nil;
		for confirm in pairs(pendingXP) do confirm(); end
		pcall(SaveKillCredit);
		Achievements.FinishPendingPlayerDeath();
	end
end);

Achievements.foreverCriteria = {
	CreditCreatureKill = CreditCreatureKill,
	InspectUnit = InspectUnitSafe,
	RecordLootSources = RecordLootSources,
	RecordXPGainKill = RecordXPGainKill,
	RecordHonorGainKill = RecordHonorGainKill,
	FlushPendingMeterSessions = FlushPendingMeterSessions,
};
