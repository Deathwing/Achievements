local Achievements = _G.Achievements;
if not Achievements then
	error("Achievements: Achievements.lua must load before AchievementsBootstrap.lua");
end

Achievements.ensureAchievementMicroButton();
Achievements.hookUpdateMicroButtons();
Achievements.hookAchievementChatLinks();
if Achievements.hookAchievementGuildBroadcast then
	Achievements.hookAchievementGuildBroadcast();
end
if Achievements.hookAddonTitles then
	Achievements.hookAddonTitles();
end
Achievements.hookItemUseCriteria();
Achievements.hookEmoteCriteria();
if Achievements.hookSimpleActionCriteria then
	Achievements.hookSimpleActionCriteria();
end

local eventFrame = CreateFrame("Frame");

local function RegisterEventSafe(event)
	local ok = pcall(eventFrame.RegisterEvent, eventFrame, event);
	return ok;
end
RegisterEventSafe("ADDON_LOADED");
RegisterEventSafe("PLAYER_ENTERING_WORLD");
RegisterEventSafe("ZONE_CHANGED_NEW_AREA");
RegisterEventSafe("PLAYER_LEVEL_UP");
RegisterEventSafe("QUEST_ACCEPTED");
RegisterEventSafe("QUEST_TURNED_IN");
RegisterEventSafe("QUEST_LOG_UPDATE");
RegisterEventSafe("MAP_EXPLORATION_UPDATED");
RegisterEventSafe("SPELLS_CHANGED");
RegisterEventSafe("LEARNED_SPELL_IN_TAB");
RegisterEventSafe("PLAYER_TALENT_UPDATE");
RegisterEventSafe("ACTIVE_TALENT_GROUP_CHANGED");
-- UNIT_AURA / UNIT_SPELLCAST_SUCCEEDED fire for every visible unit (target,
-- focus, party/raid members, nameplates). In raids that is a constant stream of
-- dispatches that all get discarded because the handlers only act on "player".
-- Filter them to the player unit so the OnEvent handler is never even entered
-- for other units. Fall back to the unfiltered registration on the rare client
-- that lacks RegisterUnitEvent.
if eventFrame.RegisterUnitEvent then
	pcall(eventFrame.RegisterUnitEvent, eventFrame, "UNIT_AURA", "player");
	pcall(eventFrame.RegisterUnitEvent, eventFrame, "UNIT_SPELLCAST_SUCCEEDED", "player");
else
	RegisterEventSafe("UNIT_AURA");
	RegisterEventSafe("UNIT_SPELLCAST_SUCCEEDED");
end
RegisterEventSafe("SKILL_LINES_CHANGED");
RegisterEventSafe("UPDATE_FACTION");
RegisterEventSafe("BAG_UPDATE_DELAYED");
RegisterEventSafe("ITEM_PUSH");
RegisterEventSafe("LOOT_READY");
RegisterEventSafe("LOOT_OPENED");
RegisterEventSafe("LOOT_CLOSED");
RegisterEventSafe("CHAT_MSG_LOOT");
RegisterEventSafe("CHAT_MSG_MONEY");
RegisterEventSafe("PLAYER_EQUIPMENT_CHANGED");
RegisterEventSafe("PLAYERBANKSLOTS_CHANGED");
RegisterEventSafe("BANKFRAME_OPENED");
RegisterEventSafe("PLAYER_MONEY");
-- Forever forbids addon combat log registration.
if type(CombatLogGetCurrentEventInfo) == "function" then
	RegisterEventSafe("COMBAT_LOG_EVENT_UNFILTERED");
end
-- Forever counts honor kills in AchievementsForeverCriteria.lua.
if not Achievements.IS_FOREVER then
	RegisterEventSafe("CHAT_MSG_COMBAT_HONOR_GAIN");
end
RegisterEventSafe("PLAYER_DEAD");
RegisterEventSafe("PLAYER_PVP_RANK_CHANGED");
RegisterEventSafe("UPDATE_BATTLEFIELD_STATUS");
RegisterEventSafe("UPDATE_BATTLEFIELD_SCORE");
if Achievements.IS_FOREVER then
	RegisterEventSafe("PVP_MATCH_COMPLETE");
end
RegisterEventSafe("BATTLEGROUND_POINTS_UPDATE");
RegisterEventSafe("PVP_WORLDSTATE_UPDATE");
RegisterEventSafe("CHAT_MSG_SYSTEM");
RegisterEventSafe("DUEL_REQUESTED");
RegisterEventSafe("DUEL_TO_THE_DEATH_REQUESTED");
RegisterEventSafe("DUEL_FINISHED");
RegisterEventSafe("CHAT_MSG_BG_SYSTEM_ALLIANCE");
RegisterEventSafe("CHAT_MSG_BG_SYSTEM_HORDE");
RegisterEventSafe("CHAT_MSG_BG_SYSTEM_NEUTRAL");
RegisterEventSafe("CHAT_MSG_TEXT_EMOTE");
RegisterEventSafe("GROUP_ROSTER_UPDATE");
-- Used to detect when guild chat is actually joined so own-achievement
-- broadcasts that fire during the early-login window can wait until they'll
-- be visible in the player's guild chat tab.
RegisterEventSafe("GUILD_ROSTER_UPDATE");
RegisterEventSafe("PLAYER_GUILD_UPDATE");
RegisterEventSafe("CHAT_MSG_GUILD");
-- World-state events differ by client (Era vs TBC vs later); RegisterEvent
-- raises on unknown event names so guard with pcall.
RegisterEventSafe("UPDATE_WORLD_STATES");
RegisterEventSafe("UPDATE_UI_WIDGET");
RegisterEventSafe("UPDATE_ALL_UI_WIDGETS");
RegisterEventSafe("AREA_POIS_UPDATED");
RegisterEventSafe("CALENDAR_UPDATE_EVENT");
RegisterEventSafe("CALENDAR_UPDATE_EVENT_LIST");
RegisterEventSafe("CURRENCY_DISPLAY_UPDATE");
RegisterEventSafe("ITEM_TEXT_BEGIN");
RegisterEventSafe("ITEM_TEXT_READY");
RegisterEventSafe("GAME_OBJECT_ACTIVATED");
RegisterEventSafe("BARBER_SHOP_SUCCESS");
RegisterEventSafe("MAIL_SHOW");
RegisterEventSafe("MAIL_INBOX_UPDATE");
RegisterEventSafe("BOSS_KILL");
RegisterEventSafe("ENCOUNTER_END");
RegisterEventSafe("LFG_UPDATE");
RegisterEventSafe("LFG_QUEUE_STATUS_UPDATE");
RegisterEventSafe("LFG_PROPOSAL_SHOW");
RegisterEventSafe("LFG_PROPOSAL_UPDATE");
RegisterEventSafe("LFG_PROPOSAL_FAILED");

local function ScheduleCriteriaRefresh(showAlerts, delay, reason)
	if Achievements.ScheduleCriteriaRefresh then
		Achievements.ScheduleCriteriaRefresh(showAlerts, delay, reason);
	elseif Achievements.RefreshCriteriaAchievements then
		Achievements.RefreshCriteriaAchievements(showAlerts);
	end
end

local CRITERIA_TYPES = Achievements.criteriaResolvers and Achievements.criteriaResolvers.criteriaTypes or {};

local function ScheduleCriteriaTypeRefresh(criteriaTypes, showAlerts, delay, reason)
	if Achievements.ScheduleCriteriaTypeRefresh then
		Achievements.ScheduleCriteriaTypeRefresh(criteriaTypes, showAlerts, delay, reason);
	else
		ScheduleCriteriaRefresh(showAlerts, delay, reason);
	end
end

eventFrame:SetScript("OnEvent", function(_, event, arg1, arg2, arg3, arg4, arg5)
	if event == "ADDON_LOADED" then
		if arg1 == "Achievements" then
			Achievements.applyAchievementShieldTexturePatch();
			Achievements.applyAchievementPlusMinusTexturePatch();
			Achievements.applyAchievementCategoryListPatch();
			Achievements.applyAchievementStatsUIPatch();
			Achievements.applyAchievementSummaryUIPatch();
			Achievements.applyAchievementComparisonUIPatch();
		elseif arg1 == "Blizzard_AchievementUI" and not Achievements.IS_FOREVER then
			-- This addon bundles its own copy of the achievement UI and never
			-- loads the native load-on-demand Blizzard_AchievementUI. If another
			-- addon force-loads it, its globals overwrite our bundled UI and
			-- break the achievement frame, so warn loudly.
			local message = "|cffff2020Achievements:|r another addon loaded Blizzard_AchievementUI. This conflicts with the achievement UI bundled by the Achievements addon and will cause errors or a broken achievement window.";
			local private = Achievements.private;
			if private and private.PrintMessage then
				private.PrintMessage(message);
			elseif DEFAULT_CHAT_FRAME then
				DEFAULT_CHAT_FRAME:AddMessage(message);
			end
		end
		return;
	end

	if event == "COMBAT_LOG_EVENT_UNFILTERED" then
		if Achievements.HandleCombatLogCriteria then
			Achievements.HandleCombatLogCriteria();
		end
		return;
	end

	if event == "CHAT_MSG_COMBAT_HONOR_GAIN" then
		if Achievements.RecordHonorGainCriteria then
			Achievements.RecordHonorGainCriteria(arg1);
		end
		return;
	end

	if event == "PLAYER_DEAD" then
		if Achievements.RecordPlayerDeath then
			Achievements.RecordPlayerDeath();
		end
		return;
	end

	if event == "CHAT_MSG_SYSTEM" then
		if Achievements.RecordDuelOutcomeFromSystemMessage then
			Achievements.RecordDuelOutcomeFromSystemMessage(arg1);
		end
		return;
	end

	if event == "DUEL_FINISHED" then
		if Achievements.RecordDuelFinished then
			Achievements.RecordDuelFinished();
		end
		return;
	end

	if event == "DUEL_REQUESTED" or event == "DUEL_TO_THE_DEATH_REQUESTED" then
		if Achievements.RecordDuelRequested then
			Achievements.RecordDuelRequested(arg1);
		end
		return;
	end

	if event == "CHAT_MSG_MONEY" then
		if Achievements.RecordMoneyChatCriteria then
			Achievements.RecordMoneyChatCriteria(arg1);
		end
		return;
	end

	if event == "MAIL_SHOW" or event == "MAIL_INBOX_UPDATE" then
		if Achievements.RecordMailboxAuctionCriteria then
			Achievements.RecordMailboxAuctionCriteria();
		end
		Achievements.RefreshCriteriaAchievements(false);
		return;
	end

	if event == "BOSS_KILL" then
		if Achievements.RecordEncounterDefeat then
			Achievements.RecordEncounterDefeat(arg1, true);
		end
		return;
	end

	if event == "ENCOUNTER_END" then
		if Achievements.RecordEncounterDefeat then
			Achievements.RecordEncounterDefeat(arg1, arg5);
		end
		return;
	end

	if event == "CHAT_MSG_TEXT_EMOTE" then
		-- Incoming text emote chat doesn't carry the original token, so we
		-- only re-fire the gated path when the local player has a target.
		-- Self-issued /emote commands are already covered by the DoEmote hook.
		return;
	end

	if event == "PLAYER_EQUIPMENT_CHANGED" then
		if Achievements.ClearCharacterScanCache then
			Achievements.ClearCharacterScanCache();
		end
		if Achievements.RecordEquippedItemSlot then
			Achievements.RecordEquippedItemSlot(arg1);
		end
		Achievements.RefreshCriteriaAchievements(true);
		return;
	end

	if event == "PLAYER_TALENT_UPDATE" or event == "ACTIVE_TALENT_GROUP_CHANGED" then
		if Achievements.ClearCharacterScanCache then
			Achievements.ClearCharacterScanCache();
		end
		if Achievements.RecordDualTalentSpecializationCriteria then
			Achievements.RecordDualTalentSpecializationCriteria();
		end
		Achievements.RefreshCriteriaAchievements(true);
		return;
	end

	if event == "UNIT_AURA" then
		if Achievements.RecordPlayerAuraCriteria then
			Achievements.RecordPlayerAuraCriteria(arg1);
		end
		return;
	end

	if event == "UNIT_SPELLCAST_SUCCEEDED" then
		if Achievements.RecordPlayerSpellcast then
			Achievements.RecordPlayerSpellcast(arg1, arg2, arg3);
		end
		return;
	end

	if event == "CHAT_MSG_LOOT" then
		if Achievements.RecordLootAcquisitionCriteria then
			Achievements.RecordLootAcquisitionCriteria(arg1);
		end
		return;
	end

	if event == "LOOT_READY" or event == "LOOT_OPENED" or event == "LOOT_CLOSED" then
		if Achievements.RecordLootWindowCriteria then
			Achievements.RecordLootWindowCriteria(event);
		end
		return;
	end

	if event == "ITEM_TEXT_BEGIN" or event == "ITEM_TEXT_READY" or event == "GAME_OBJECT_ACTIVATED" then
		if Achievements.RecordGameObjectTextCriteria then
			Achievements.RecordGameObjectTextCriteria();
		end
		return;
	end

	if event == "AREA_POIS_UPDATED" then
		-- AREA_POIS_UPDATED fires on ordinary open-world subzone changes, where
		-- area-POI/world-state criteria can never apply. Skip the area-POI sweep
		-- and full refresh unless we're actually in a world-state context
		-- (battleground/arena or a zone exposing a world-state UI).
		if not Achievements.HasActiveWorldStateContext or Achievements.HasActiveWorldStateContext() then
			if Achievements.RecordWorldStateScan then
				Achievements.RecordWorldStateScan();
			end
			if Achievements.RequestBattlefieldObjectiveScore then
				Achievements.RequestBattlefieldObjectiveScore();
			end
			Achievements.RefreshCriteriaAchievements(false);
		end
		return;
	end

	if event == "UPDATE_WORLD_STATES" or event == "UPDATE_UI_WIDGET" or event == "UPDATE_ALL_UI_WIDGETS" or event == "UPDATE_BATTLEFIELD_SCORE" or event == "BATTLEGROUND_POINTS_UPDATE" or event == "PVP_WORLDSTATE_UPDATE" then
		if Achievements.RecordWorldStateScan then
			Achievements.RecordWorldStateScan();
		end
		local recorded = event == "UPDATE_BATTLEFIELD_SCORE" and Achievements.RecordBattlefieldObjectives and Achievements.RecordBattlefieldObjectives();
		Achievements.RefreshCriteriaAchievements(recorded == true);
		return;
	end

	if event == "CHAT_MSG_BG_SYSTEM_ALLIANCE" or event == "CHAT_MSG_BG_SYSTEM_HORDE" or event == "CHAT_MSG_BG_SYSTEM_NEUTRAL" then
		if Achievements.RecordBattlegroundWorldStateMessage then
			Achievements.RecordBattlegroundWorldStateMessage(arg1);
		end
		if Achievements.RecordWorldStateScan then
			Achievements.RecordWorldStateScan();
		end
		if Achievements.RequestBattlefieldObjectiveScore then
			Achievements.RequestBattlefieldObjectiveScore();
		end
		Achievements.RefreshCriteriaAchievements(false);
		return;
	end

	if event == "PVP_MATCH_COMPLETE" then
		if Achievements.RequestBattlefieldObjectiveScore then
			Achievements.RequestBattlefieldObjectiveScore();
		end
		return;
	end

	if event == "CALENDAR_UPDATE_EVENT" or event == "CALENDAR_UPDATE_EVENT_LIST" then
		Achievements.RefreshCriteriaAchievements(false);
		return;
	end

	if event == "LFG_UPDATE" or event == "LFG_QUEUE_STATUS_UPDATE" or event == "LFG_PROPOSAL_SHOW" or event == "LFG_PROPOSAL_UPDATE" or event == "LFG_PROPOSAL_FAILED" then
		if Achievements.RecordLFGState then
			Achievements.RecordLFGState(event);
		end
		Achievements.RefreshCriteriaAchievements(false);
		return;
	end

	if event == "GROUP_ROSTER_UPDATE" then
		if Achievements.RecordCriteriaFail and Achievements.criteriaResolvers and Achievements.criteriaResolvers.criteriaFailEvents then
			Achievements.RecordCriteriaFail(Achievements.criteriaResolvers.criteriaFailEvents.MODIFY_PARTY_STATUS, 0);
		end
		Achievements.RefreshCriteriaAchievements(false);
		return;
	end

	if event == "GUILD_ROSTER_UPDATE" or event == "PLAYER_GUILD_UPDATE" or event == "CHAT_MSG_GUILD" then
		if Achievements.MarkGuildAnnouncementsReady then
			C_Timer.After(2, Achievements.MarkGuildAnnouncementsReady);
		end
		return;
	end

	if event == "PLAYER_LEVEL_UP" and arg1 then
		if Achievements.RecordCriteriaStart and Achievements.criteriaResolvers and Achievements.criteriaResolvers.criteriaStartEvents then
			Achievements.RecordCriteriaStart(Achievements.criteriaResolvers.criteriaStartEvents.REACH_LEVEL, arg1);
		end
		ScheduleCriteriaTypeRefresh({ CRITERIA_TYPES.REACH_LEVEL, CRITERIA_TYPES.GAIN_LEVELS }, true, 0.75, "level-up");
		return;
	end

	if event == "BAG_UPDATE_DELAYED" or event == "ITEM_PUSH" or event == "PLAYERBANKSLOTS_CHANGED" then
		if Achievements.ClearCharacterScanCache then
			Achievements.ClearCharacterScanCache();
		end
		if event == "BAG_UPDATE_DELAYED" and Achievements.ScheduleLootedItemBackfill then
			Achievements.ScheduleLootedItemBackfill();
		end
		ScheduleCriteriaRefresh(true, 0.35, event);
		return;
	end

	if event == "BANKFRAME_OPENED" then
		if Achievements.BackfillBankLootedItems and Achievements.BackfillBankLootedItems() then
			ScheduleCriteriaRefresh(true, 0.35, event);
		end
		return;
	end

	if event == "PLAYER_MONEY" then
		if Achievements.RecordPlayerMoneySnapshot then
			Achievements.RecordPlayerMoneySnapshot();
		end
		ScheduleCriteriaRefresh(false, 0.15, "player-money");
		return;
	end

	if event == "MAP_EXPLORATION_UPDATED" then
		-- Subzone changes fire this frequently. Incrementally merge only the
		-- current map's newly revealed overlays instead of dropping and
		-- rebuilding the whole all-maps exploration cache, and only schedule a
		-- scoped refresh of exploration criteria when something actually
		-- changed. Falling back to the full path keeps correctness on clients
		-- without the incremental helper.
		if Achievements.UpdateExplorationForCurrentMap then
			if Achievements.UpdateExplorationForCurrentMap() then
				ScheduleCriteriaTypeRefresh({ CRITERIA_TYPES.REVEAL_WORLD_MAP_OVERLAY }, true, 0.35, event);
			end
			return;
		end
		if Achievements.ClearExplorationCache then
			Achievements.ClearExplorationCache();
		end
		ScheduleCriteriaTypeRefresh({ CRITERIA_TYPES.REVEAL_WORLD_MAP_OVERLAY }, true, 0.35, event);
		return;
	end

	if event == "ZONE_CHANGED_NEW_AREA" then
		-- Explored overlays are permanent. Keeping the existing cache avoids a
		-- full all-map overlay rebuild on every loading screen/zone transition;
		-- MAP_EXPLORATION_UPDATED incrementally merges newly revealed overlays.
		-- World-state scans are only useful in battleground/arena contexts and
		-- can be expensive on clients that expose many area POIs.
		if (not Achievements.HasActiveWorldStateContext) or Achievements.HasActiveWorldStateContext() then
			if Achievements.RecordWorldStateScan then
				Achievements.RecordWorldStateScan();
			end
		end
		ScheduleCriteriaRefresh(false, 0.35, event);
		return;
	end

	if Achievements.ClearQuestCompletionCache then
		Achievements.ClearQuestCompletionCache();
	end
	-- The full exploration cache is expensive to build and explored overlays
	-- never become unexplored. Only reset it for initial world-state backfill;
	-- MAP_EXPLORATION_UPDATED maintains it incrementally after that.
	if event == "PLAYER_ENTERING_WORLD" and Achievements.ClearExplorationCache then
		Achievements.ClearExplorationCache();
	end
	if Achievements.ClearCharacterScanCache then
		Achievements.ClearCharacterScanCache();
	end

	Achievements.ensureAchievementMicroButton();
	Achievements.hookUpdateMicroButtons();
	Achievements.hookAchievementChatLinks();
	if Achievements.hookAchievementGuildBroadcast then
		Achievements.hookAchievementGuildBroadcast();
	end
	if Achievements.hookAddonTitles then
		Achievements.hookAddonTitles();
	end
	Achievements.hookItemUseCriteria();
	Achievements.hookEmoteCriteria();
	if Achievements.hookSimpleActionCriteria then
		Achievements.hookSimpleActionCriteria();
	end
	Achievements.applyAchievementShieldTexturePatch();
	Achievements.applyAchievementSummaryUIPatch();
	Achievements.WatchFrame_Update();

	if event == "PLAYER_LEVEL_UP" and arg1 then
		if Achievements.RecordCriteriaStart and Achievements.criteriaResolvers and Achievements.criteriaResolvers.criteriaStartEvents then
			Achievements.RecordCriteriaStart(Achievements.criteriaResolvers.criteriaStartEvents.REACH_LEVEL, arg1);
		end
		ScheduleCriteriaTypeRefresh({ CRITERIA_TYPES.REACH_LEVEL, CRITERIA_TYPES.GAIN_LEVELS }, true, 0.75, "level-up");
	elseif event == "QUEST_ACCEPTED" then
		if Achievements.RecordQuestAccepted then
			Achievements.RecordQuestAccepted(arg1);
		end
		Achievements.RefreshCriteriaAchievements(false);
	elseif event == "QUEST_TURNED_IN" then
		if Achievements.RecordQuestTurnedIn then
			Achievements.RecordQuestTurnedIn(arg1, arg3);
		end
		if Achievements.RecordDailyQuestResetCheck then
			Achievements.RecordDailyQuestResetCheck();
		end
		Achievements.RefreshCriteriaAchievements(true);
	elseif event == "QUEST_LOG_UPDATE" then
		if Achievements.RecordDailyQuestResetCheck then
			Achievements.RecordDailyQuestResetCheck();
		end
		Achievements.RefreshCriteriaAchievements(false);
	elseif event == "SPELLS_CHANGED" or event == "LEARNED_SPELL_IN_TAB" then
		if Achievements.RecordDualTalentSpecializationCriteria then
			Achievements.RecordDualTalentSpecializationCriteria();
		end
		ScheduleCriteriaTypeRefresh({ CRITERIA_TYPES.LEARN_OR_KNOW_SPELL, CRITERIA_TYPES.LEARN_SPELL_FROM_SKILL_LINE }, true, 0.35, event);
	elseif event == "SKILL_LINES_CHANGED" then
		ScheduleCriteriaTypeRefresh({ CRITERIA_TYPES.SKILL_RAISED, CRITERIA_TYPES.SKILL_STEP, CRITERIA_TYPES.LEARN_SPELL_FROM_SKILL_LINE, CRITERIA_TYPES.LEARN_TRADESKILL_SKILL_LINE }, true, 0.35, event);
	elseif event == "UPDATE_FACTION" then
		ScheduleCriteriaTypeRefresh({ CRITERIA_TYPES.REPUTATION_GAINED, CRITERIA_TYPES.TOTAL_EXALTED_FACTIONS, CRITERIA_TYPES.TOTAL_REVERED_FACTIONS, CRITERIA_TYPES.TOTAL_HONORED_FACTIONS, CRITERIA_TYPES.TOTAL_FACTIONS_ENCOUNTERED }, true, 0.35, event);
	elseif event == "CURRENCY_DISPLAY_UPDATE" then
		if Achievements.RecordCurrencyScan then
			Achievements.RecordCurrencyScan();
		end
		ScheduleCriteriaTypeRefresh(CRITERIA_TYPES.CURRENCY_GAINED, true, 0.35, event);
	elseif event == "PLAYER_MONEY" then
		if Achievements.RecordPlayerMoneySnapshot then
			Achievements.RecordPlayerMoneySnapshot();
		end
		Achievements.RefreshCriteriaAchievements(false);
	elseif event == "BARBER_SHOP_SUCCESS" then
		if Achievements.RecordBarberShopCriteria then
			Achievements.RecordBarberShopCriteria();
		end
		Achievements.RefreshCriteriaAchievements(true);
	elseif event == "BAG_UPDATE_DELAYED" or event == "ITEM_PUSH" or event == "PLAYERBANKSLOTS_CHANGED" then
		Achievements.RefreshCriteriaAchievements(true);
	elseif event == "PLAYER_PVP_RANK_CHANGED" then
		Achievements.RefreshCriteriaAchievements(true);
	elseif event == "PLAYER_ENTERING_WORLD" then
		if Achievements.RecordWorldStateScan then
			Achievements.RecordWorldStateScan();
		end
		if Achievements.BackfillCurrentState then
			Achievements.BackfillCurrentState(arg2 == true, arg1 == true);
		else
			Achievements.RefreshCriteriaAchievements(false);
		end
		if Achievements.RequestBattlefieldObjectiveScore then
			Achievements.RequestBattlefieldObjectiveScore();
		end
		if Achievements.ScheduleEndFirstLoginInitialGrant then
			Achievements.ScheduleEndFirstLoginInitialGrant();
		end
		-- Safety net: even if no guild events fire (player not in a guild,
		-- or events were missed) drain the queue 15s after entering world.
		if Achievements.MarkGuildAnnouncementsReady then
			C_Timer.After(15, Achievements.MarkGuildAnnouncementsReady);
		end
	elseif event == "UPDATE_BATTLEFIELD_STATUS" then
		if Achievements.RecordWorldStateScan then
			Achievements.RecordWorldStateScan();
		end
		if Achievements.RecordBattlegroundWin then
			Achievements.RecordBattlegroundWin();
		end
		if Achievements.RequestBattlefieldObjectiveScore then
			Achievements.RequestBattlefieldObjectiveScore();
		end
		if Achievements.RecordArenaParticipation then
			Achievements.RecordArenaParticipation();
		end
		if Achievements.RecordArenaWin then
			Achievements.RecordArenaWin();
		end
		Achievements.RefreshCriteriaAchievements(false);
	end
end);
