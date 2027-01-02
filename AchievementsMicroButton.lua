local Achievements = _G.Achievements;
if not Achievements then
	error("Achievements: Achievements.lua must load before AchievementsMicroButton.lua");
end

local Private = Achievements.private;
local UIName = Private.UIName;
local FOREVER = Achievements.IS_FOREVER;
local API = FOREVER and Achievements or _G;

local LEGACY_MICRO_BUTTON_SCALE = Private.LEGACY_MICRO_BUTTON_SCALE or 0.9;
local LEGACY_MICRO_BUTTON_SPACING = Private.LEGACY_MICRO_BUTTON_SPACING or -3;
local LEGACY_MICRO_BUTTON_BASE_X = 552 + 42;
local LEGACY_MICRO_BUTTON_BASE_Y = 4;
local LEGACY_MAIN_MENU_BAR_WIDTH = 1024;
local LEGACY_MAIN_MENU_BAR_HEIGHT = 53;
local LEGACY_MAIN_MENU_BAR_ART_HEIGHT = 43;
local LEGACY_MAIN_MENU_BAR_XP_HEIGHT = 13;
local LEGACY_MAIN_MENU_BAR_MAX_LEVEL_HEIGHT = 7;

local nativeAchievementUILoadReason;
local achievementMicroButtonInserted;
local microMenuButtonInfoHooked;
local updateMicroButtonsHooked;
local achievementShieldOnLoadPatched;
local achievementComparisonShieldDisplayPatched;
local achievementComparisonShieldButtonPatched;
local achievementStatsUIPatched;
local achievementSummaryUIPatched;
local achievementComparisonUIPatched;
local achievementSummaryStatisticSelectionPatched;
local achievementCriteriaRefreshUIPatched;
local originalAchievementFrameStatsOnEvent;
local statsUICacheVersion = 0;
local statsUIDisplayCache = {
	category = nil,
	version = nil,
	rows = {},
};
local comparisonStatsUIDisplayCache = {
	category = nil,
	version = nil,
	rows = {},
};

local function IsInCombatLockdown()
	return InCombatLockdown() == true;
end

local function PrintMessage(message)
	if Private.PrintMessage then
		Private.PrintMessage(message);
	elseif DEFAULT_CHAT_FRAME then
		DEFAULT_CHAT_FRAME:AddMessage(message);
	end
end

local function SetAchievementMicroButtonTooltip(button)
	local title = ACHIEVEMENT_BUTTON or "Achievements";
	button.tooltipText = MicroButtonTooltipText(title, "TOGGLEACHIEVEMENT");

	button.newbieText = NEWBIE_TOOLTIP_ACHIEVEMENT or "View information about your achievements and statistics.";
end

local function ConfigureAchievementMicroButton(button)
	if not pcall(LoadMicroButtonTextures, button, FOREVER and "Achievements" or "Achievement") then
		pcall(LoadMicroButtonTextures, button, "Achievement");
	end

	SetAchievementMicroButtonTooltip(button);
	button:SetScript("OnEvent", SetAchievementMicroButtonTooltip);
	button:SetScript("OnClick", function()
		Achievements.ToggleAchievementFrame();
	end);
	button:Show();
end

local function InsertAchievementMicroButtonName()
	if IsInCombatLockdown() then
		return;
	end

	if type(MICRO_BUTTONS) ~= "table" then
		return;
	end

	for _, buttonName in ipairs(MICRO_BUTTONS) do
		if buttonName == "AchievementMicroButton" then
			return;
		end
	end

	local insertIndex = #MICRO_BUTTONS + 1;
	for index, buttonName in ipairs(MICRO_BUTTONS) do
		if buttonName == "QuestLogMicroButton" then
			insertIndex = index;
			break;
		end
	end

	table.insert(MICRO_BUTTONS, insertIndex, "AchievementMicroButton");
end

local function InsertAchievementMicroButtonInfo(buttonInfos, button)
	if IsInCombatLockdown() then
		return buttonInfos;
	end

	if type(buttonInfos) ~= "table" or not button or not MicroMenuUtil or not MicroMenuUtil.GenerateButtonInfo then
		return buttonInfos;
	end

	for _, buttonInfo in ipairs(buttonInfos) do
		if buttonInfo.button == button then
			return buttonInfos;
		end
	end

	local insertIndex = #buttonInfos + 1;
	for index, buttonInfo in ipairs(buttonInfos) do
		if buttonInfo.button == QuestLogMicroButton then
			insertIndex = index;
			break;
		end
	end

	table.insert(buttonInfos, insertIndex, MicroMenuUtil.GenerateButtonInfo(button));
	return buttonInfos;
end

local function HookMicroMenuButtonInfos()
	if microMenuButtonInfoHooked or not MicroMenuMixin or not MicroMenuMixin.GenerateButtonInfos then
		return;
	end

	local originalGenerateButtonInfos = MicroMenuMixin.GenerateButtonInfos;
	MicroMenuMixin.GenerateButtonInfos = function(self)
		local buttonInfos = originalGenerateButtonInfos(self);
		return InsertAchievementMicroButtonInfo(buttonInfos, AchievementMicroButton);
	end;
	microMenuButtonInfoHooked = true;
end

local function InsertAchievementMicroButtonIntoLiveMenu(button)
	if IsInCombatLockdown() then
		return;
	end

	if achievementMicroButtonInserted or not button or not MicroMenu or not MicroMenu.AddButton then
		return;
	end

	local alreadyInMenu = button.GetParent and button:GetParent() == MicroMenu and button.layoutIndex;
	if not alreadyInMenu then
		MicroMenu:AddButton(button);
	end

	local desiredIndex = QuestLogMicroButton and QuestLogMicroButton.layoutIndex;
	if desiredIndex and button.layoutIndex and button.layoutIndex > desiredIndex then
		for _, child in ipairs({ MicroMenu:GetChildren() }) do
			if child ~= button and child.layoutIndex and child.layoutIndex >= desiredIndex then
				child.layoutIndex = child.layoutIndex + 1;
			end
		end

		button.layoutIndex = desiredIndex;
	end

	local numButtons = 0;
	for _, child in ipairs({ MicroMenu:GetChildren() }) do
		if child.layoutIndex then
			numButtons = math.max(numButtons, child.layoutIndex);
		end
	end

	MicroMenu.numButtons = numButtons;
	MicroMenu.stride = MicroMenu.isStacked and math.floor(numButtons / 2) or numButtons;
	MicroMenu:MarkDirty();
	MicroMenu:Layout();

	if MicroMenuContainer and MicroMenuContainer.Layout then
		MicroMenuContainer:Layout();
	end

	achievementMicroButtonInserted = true;
end

local function SetBottomPoint(frame, relativeTo, x, y)
	if not frame or not relativeTo then
		return;
	end

	frame:ClearAllPoints();
	frame:SetPoint("BOTTOM", relativeTo, "BOTTOM", x, y or 0);
end

local function ApplyLegacyMicroButtonScale(...)
	for index = 1, select("#", ...) do
		local button = select(index, ...);
		if button and button.SetScale then
			button:SetScale(LEGACY_MICRO_BUTTON_SCALE);
		end
	end
end

local function ApplyLegacyMainMenuBarStockLayout()
	if not MainMenuBar or not MainMenuBarArtFrame then
		return;
	end

	local parent = MainMenuBar:GetParent() or UIParent;

	MainMenuBar:ClearAllPoints();
	MainMenuBar:SetPoint("BOTTOM", parent, "BOTTOM", 0, 0);
	MainMenuBar:SetSize(LEGACY_MAIN_MENU_BAR_WIDTH, LEGACY_MAIN_MENU_BAR_HEIGHT);

	if MainMenuExpBar then
		MainMenuExpBar:SetSize(LEGACY_MAIN_MENU_BAR_WIDTH, LEGACY_MAIN_MENU_BAR_XP_HEIGHT);
	end

	if MainMenuBarMaxLevelBar then
		MainMenuBarMaxLevelBar:SetSize(LEGACY_MAIN_MENU_BAR_WIDTH, LEGACY_MAIN_MENU_BAR_MAX_LEVEL_HEIGHT);
	end

	SetBottomPoint(MainMenuBarTexture0, MainMenuBarArtFrame, -384, 0);
	SetBottomPoint(MainMenuBarTexture1, MainMenuBarArtFrame, -128, 0);
	SetBottomPoint(MainMenuBarTexture2, MainMenuBarArtFrame, 128, 0);
	if MainMenuBarTextureExtender then
		MainMenuBarTextureExtender:Hide();
	end
	if MainMenuBarTexture3 then
		MainMenuBarTexture3:SetSize(256, LEGACY_MAIN_MENU_BAR_ART_HEIGHT);
		SetBottomPoint(MainMenuBarTexture3, MainMenuBarArtFrame, 384, 0);
	end

	SetBottomPoint(MainMenuBarLeftEndCap, MainMenuBarArtFrame, -544, 0);
	SetBottomPoint(MainMenuBarRightEndCap, MainMenuBarArtFrame, 544, 0);

	SetBottomPoint(MainMenuXPBarTexture0, MainMenuExpBar, -384, 3);
	SetBottomPoint(MainMenuXPBarTexture1, MainMenuExpBar, -128, 3);
	SetBottomPoint(MainMenuXPBarTexture2, MainMenuExpBar, 128, 3);
	if MainMenuXPBarTexture3 then
		MainMenuXPBarTexture3:SetSize(256, 10);
		SetBottomPoint(MainMenuXPBarTexture3, MainMenuExpBar, 384, 3);
	end

	if MainMenuBarPageNumber then
		MainMenuBarPageNumber:ClearAllPoints();
		MainMenuBarPageNumber:SetPoint("CENTER", MainMenuBarArtFrame, "CENTER", 30, -5);
	end

	if ActionBarUpButton then
		ActionBarUpButton:ClearAllPoints();
		ActionBarUpButton:SetPoint("CENTER", MainMenuBarArtFrame, "TOPLEFT", 522, -22);
	end
	if ActionBarDownButton then
		ActionBarDownButton:ClearAllPoints();
		ActionBarDownButton:SetPoint("CENTER", MainMenuBarArtFrame, "TOPLEFT", 522, -42);
	end

end

local function LayoutLegacyAchievementMicroButton(button)
	if IsInCombatLockdown() then
		return false;
	end

	if MicroMenu and MicroMenu.AddButton then
		return false;
	end

	if not button or not CharacterMicroButton or not SpellbookMicroButton or not TalentMicroButton or not QuestLogMicroButton or not SocialsMicroButton then
		return false;
	end

	local parent = CharacterMicroButton:GetParent() or UIParent;
	button:SetParent(parent);
	button:SetFrameStrata(QuestLogMicroButton:GetFrameStrata());
	button:SetFrameLevel(QuestLogMicroButton:GetFrameLevel());
	ApplyLegacyMicroButtonScale(CharacterMicroButton, SpellbookMicroButton, TalentMicroButton, button, QuestLogMicroButton, SocialsMicroButton, GuildMicroButton, WorldMapMicroButton, MainMenuMicroButton, HelpMicroButton);
	button:ClearAllPoints();

	if TalentMicroButton:IsShown() then
		button:SetPoint("BOTTOMLEFT", TalentMicroButton, "BOTTOMRIGHT", LEGACY_MICRO_BUTTON_SPACING, 0);
	else
		button:SetPoint("BOTTOMLEFT", TalentMicroButton, "BOTTOMLEFT", 0, 0);
	end

	QuestLogMicroButton:ClearAllPoints();
	QuestLogMicroButton:SetPoint("BOTTOMLEFT", button, "BOTTOMRIGHT", LEGACY_MICRO_BUTTON_SPACING, 0);

	SocialsMicroButton:ClearAllPoints();
	SocialsMicroButton:SetPoint("BOTTOMLEFT", QuestLogMicroButton, "BOTTOMRIGHT", LEGACY_MICRO_BUTTON_SPACING, 0);

	if GuildMicroButton then
		GuildMicroButton:ClearAllPoints();
		GuildMicroButton:SetPoint("CENTER", SocialsMicroButton, "CENTER", 0, 0);
	end

	if WorldMapMicroButton then
		WorldMapMicroButton:ClearAllPoints();
		WorldMapMicroButton:SetPoint("BOTTOMLEFT", GuildMicroButton or SocialsMicroButton, "BOTTOMRIGHT", LEGACY_MICRO_BUTTON_SPACING, 0);
	end

	if MainMenuMicroButton and WorldMapMicroButton then
		MainMenuMicroButton:ClearAllPoints();
		MainMenuMicroButton:SetPoint("BOTTOMLEFT", WorldMapMicroButton, "BOTTOMRIGHT", LEGACY_MICRO_BUTTON_SPACING, 0);
	end

	if HelpMicroButton and MainMenuMicroButton then
		HelpMicroButton:ClearAllPoints();
		HelpMicroButton:SetPoint("BOTTOMLEFT", MainMenuMicroButton, "BOTTOMRIGHT", LEGACY_MICRO_BUTTON_SPACING, 0);
	end

	if MainMenuBarArtFrame then
		ApplyLegacyMainMenuBarStockLayout();
		MICRO_BUTTONS_X_OFFSET = math.max(MICRO_BUTTONS_X_OFFSET or 0, 0);
		CharacterMicroButton:ClearAllPoints();
		CharacterMicroButton:SetPoint("BOTTOMLEFT", MainMenuBarArtFrame, "BOTTOMLEFT", LEGACY_MICRO_BUTTON_BASE_X + MICRO_BUTTONS_X_OFFSET, LEGACY_MICRO_BUTTON_BASE_Y);
	end

	button:Show();
	return true;
end

-- Leave Forever's secure grid, button scripts and layout indices to Blizzard.
local foreverButton;
local stockPoints = {};

local function RestoreForeverButtons()
	if IsInCombatLockdown() then return; end
	for child, saved in pairs(stockPoints) do
		if not child:IsForbidden() and not child:IsProtected() then
			if child:GetParent() == MicroMenu then
				local point, relative, anchor, x, y = child:GetPoint(1);
				if point == "CENTER" and relative == MicroMenu and anchor == "CENTER" and child:GetNumPoints() == 1
					and not Private.IsSecret(x) and not Private.IsSecret(y)
					and math.abs(x - saved.dx) < 0.01 and math.abs(y - saved.dy) < 0.01 then
					child:ClearAllPoints();
					child:SetPoint(saved.point, MicroMenu, saved.point, saved.x, saved.y);
				end
				local scale = child:GetScale();
				if not Private.IsSecret(scale) and math.abs(scale - saved.scale) < 0.0001 then child:SetScale(1); end
			end
			stockPoints[child] = nil;
		end
	end
end

local function PositionForeverButton(button)
	RestoreForeverButtons();
	if next(stockPoints) then return false; end
	if not MicroMenu:IsVisible() or MicroMenu:GetParent() ~= MicroMenuContainer or MicroMenu.isStacked
		or (EditModeManagerFrame and EditModeManagerFrame:IsEditModeActive()) then
		return false;
	end

	local children = MicroMenu:GetLayoutChildren();
	local quest, points = nil, {};
	for index, child in ipairs(children) do
		if not child.GetScale or child:IsForbidden() or child:IsProtected() or child:GetParent() ~= MicroMenu
			or child:GetNumPoints() ~= 1 then return false; end
		local scale = child:GetScale();
		if Private.IsSecret(scale) or scale ~= 1 then return false; end
		local point, relative, anchor, x, y = child:GetPoint(1);
		if relative ~= MicroMenu or point ~= anchor or Private.IsSecret(x) or Private.IsSecret(y) then return false; end
		if point ~= "TOPLEFT" and point ~= "TOPRIGHT" and point ~= "BOTTOMLEFT" and point ~= "BOTTOMRIGHT" then return false; end
		points[child] = { point = point, x = x, y = y };
		if child == QuestLogMicroButton then quest = index; end
	end
	if not quest then return false; end

	local horizontal = MicroMenu.isHorizontal;
	local width, height = MicroMenu:GetSize();
	local menuScale, parentScale = MicroMenu:GetEffectiveScale(), MicroMenuContainer:GetEffectiveScale();
	if Private.IsSecret(width) or Private.IsSecret(height) or Private.IsSecret(menuScale) or Private.IsSecret(parentScale) then return false; end
	local w, h = button:GetSize();
	local size = horizontal and w or h;
	local spacing = size + (horizontal and MicroMenu.childXPadding or MicroMenu.childYPadding);
	local span = horizontal and width or height;
	if span < size or spacing <= 0 then return false; end
	local scale = math.min(1, span / (size + #children * spacing));
	local dx = horizontal and (MicroMenu.layoutFramesGoingRight and spacing or -spacing) or 0;
	local dy = horizontal and 0 or (MicroMenu.layoutFramesGoingUp and spacing or -spacing);

	-- Fit one more icon inside the existing row without moving the bags or action bars.
	stockPoints = points;
	table.insert(children, quest, button);
	for index, child in ipairs(children) do
		local offset = index - (#children + 1) / 2;
		if child ~= button then
			local saved = points[child];
			saved.scale, saved.dx, saved.dy = scale, dx * offset, dy * offset;
		end
		child:SetScale(child == button and scale * menuScale / parentScale or scale);
		child:ClearAllPoints();
		child:SetPoint("CENTER", MicroMenu, "CENTER", dx * offset, dy * offset);
	end
	return true;
end

local function EnsureForeverButton()
	if foreverButton or IsInCombatLockdown() or not MicroMenu or not MicroMenuContainer then return foreverButton; end
	local button = CreateFrame("Button", nil, MicroMenuContainer, "QuickKeybindButtonTemplate");
	foreverButton = button;
	button:Hide();
	button:SetSize(32, 40);
	button:SetHitRectInsets(3, 3, 3, 3);
	button:SetFrameLevel(MicroMenu:GetFrameLevel() + 2);
	button.commandName = "TOGGLEACHIEVEMENT";
	button.Background = button:CreateTexture(nil, "BACKGROUND");
	button.Background:SetPoint("CENTER");
	LoadMicroButtonTextures(button, "Achievements");
	button:HookScript("OnEnter", function(self)
		if KeybindFrames_InQuickKeybindMode() then return; end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
		GameTooltip:SetText(MicroButtonTooltipText(ACHIEVEMENT_BUTTON or "Achievements", self.commandName));
		GameTooltip:Show();
	end);
	button:HookScript("OnLeave", function(self)
		if GameTooltip:GetOwner() == self then GameTooltip:Hide(); end
	end);
	button:HookScript("OnClick", function()
		if not KeybindFrames_InQuickKeybindMode() then Achievements.ToggleAchievementFrame(); end
	end);

	local queued;
	local function Refresh()
		if IsInCombatLockdown() then return; end
		button:SetShown(PositionForeverButton(button));
		Achievements.AchievementMicroButton_Update();
	end
	local function QueueRefresh()
		if not queued and not IsInCombatLockdown() then
			queued = true;
			C_Timer.After(0, function()
				queued = false;
				Refresh();
			end);
		end
	end
	for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED", "EDIT_MODE_LAYOUTS_UPDATED",
		"DISPLAY_SIZE_CHANGED", "UI_SCALE_CHANGED", "UPDATE_OVERRIDE_ACTIONBAR" }) do
		pcall(button.RegisterEvent, button, event);
	end
	button:SetScript("OnEvent", QueueRefresh);
	-- Restore normal sizes before the grid measures its children, then fit the row again.
	hooksecurefunc(MicroMenu, "ShouldUpdateLayout", RestoreForeverButtons);
	hooksecurefunc(MicroMenu, "Layout", Refresh);
	EventRegistry:RegisterCallback("EditMode.Enter", QueueRefresh, button);
	EventRegistry:RegisterCallback("EditMode.Exit", QueueRefresh, button);
	QueueRefresh();
	return button;
end

local function EnsureAchievementMicroButton()
	if FOREVER then return EnsureForeverButton(); end
	if AchievementMicroButton then
		if IsInCombatLockdown() then
			return AchievementMicroButton;
		end

		InsertAchievementMicroButtonName();
		HookMicroMenuButtonInfos();
		InsertAchievementMicroButtonIntoLiveMenu(AchievementMicroButton);
		LayoutLegacyAchievementMicroButton(AchievementMicroButton);
		return AchievementMicroButton;
	end

	if IsInCombatLockdown() then
		return nil;
	end

	if not CreateFrame or not UIParent then
		return nil;
	end

	local created, button = pcall(CreateFrame, "Button", "AchievementMicroButton", UIParent, "MainMenuBarMicroButton");
	if not created or not button then
		return nil;
	end

	ConfigureAchievementMicroButton(button);
	InsertAchievementMicroButtonName();
	HookMicroMenuButtonInfos();
	InsertAchievementMicroButtonIntoLiveMenu(button);
	LayoutLegacyAchievementMicroButton(button);

	return button;
end

local function HookUpdateMicroButtons()
	if FOREVER or updateMicroButtonsHooked or not UpdateMicroButtons then
		return;
	end

	local secureHook = rawget(_G, "hooksecurefunc");
	if secureHook then
		secureHook("UpdateMicroButtons", function()
			Achievements.AchievementMicroButton_Update();
		end);
		updateMicroButtonsHooked = true;
		return;
	end

	local originalUpdateMicroButtons = UpdateMicroButtons;
	UpdateMicroButtons = function(...)
		originalUpdateMicroButtons(...);
		Achievements.AchievementMicroButton_Update();
	end;
	updateMicroButtonsHooked = true;
end

local function SetAchievementShieldTextureCoords(shield, saturated)
	if not shield or not shield.icon or not shield.icon.SetTexCoord then
		return;
	end

	if saturated then
		shield.icon:SetTexCoord(0, 0.5, 0, 0.5);
	else
		shield.icon:SetTexCoord(0.5, 1, 0, 0.5);
	end
end

local function SaturateAchievementShield(shield)
	SetAchievementShieldTextureCoords(shield, true);
end

local function DesaturateAchievementShield(shield)
	SetAchievementShieldTextureCoords(shield, false);
end

local function PatchAchievementShieldInstance(shield, saturated)
	if not shield then
		return;
	end
	shield.Saturate = SaturateAchievementShield;
	shield.Desaturate = DesaturateAchievementShield;
	SetAchievementShieldTextureCoords(shield, saturated == true);
end

local function PatchComparisonButtonShields(button)
	if not button then
		return;
	end
	if button.player and button.player.shield then
		PatchAchievementShieldInstance(button.player.shield, button.player.completed == true);
	end
	if button.friend and button.friend.shield then
		PatchAchievementShieldInstance(button.friend.shield, button.friend.completed == true);
	end
end

local function PatchVisibleComparisonShields()
	if AchievementsFrameComparisonContainer and AchievementsFrameComparisonContainer.buttons then
		for _, button in ipairs(AchievementsFrameComparisonContainer.buttons) do
			PatchComparisonButtonShields(button);
		end
	end
end

local function PatchComparisonShieldDisplayFunction()
	if not AchievementsFrameComparison_DisplayAchievement or achievementComparisonShieldDisplayPatched then
		return;
	end
	local originalDisplayAchievement = AchievementsFrameComparison_DisplayAchievement;
	AchievementsFrameComparison_DisplayAchievement = function(button, ...)
		originalDisplayAchievement(button, ...);
		PatchComparisonButtonShields(button);
	end;
	achievementComparisonShieldDisplayPatched = true;
end

local function PatchComparisonShieldButtonFunctions()
	if achievementComparisonShieldButtonPatched then
		return;
	end
	if not _G[UIName("AchievementComparisonPlayerButton_OnLoad")] and not _G[UIName("AchievementComparisonFriendButton_OnLoad")] then
		return;
	end

	if _G[UIName("AchievementComparisonPlayerButton_OnLoad")] then
		local originalPlayerOnLoad = _G[UIName("AchievementComparisonPlayerButton_OnLoad")];
		_G[UIName("AchievementComparisonPlayerButton_OnLoad")] = function(button, ...)
			originalPlayerOnLoad(button, ...);
			PatchAchievementShieldInstance(button and button.shield, false);
		end;
	end

	if _G[UIName("AchievementComparisonFriendButton_OnLoad")] then
		local originalFriendOnLoad = _G[UIName("AchievementComparisonFriendButton_OnLoad")];
		_G[UIName("AchievementComparisonFriendButton_OnLoad")] = function(button, ...)
			originalFriendOnLoad(button, ...);
			PatchAchievementShieldInstance(button and button.shield, false);
		end;
	end

	achievementComparisonShieldButtonPatched = true;
end

local function ApplyAchievementShieldTexturePatch()
	if _G[UIName("AchievementShield_SetPoints")] then
		_G[UIName("AchievementShield_SetPoints")] = function(points, pointString, normalFont, smallFont)
			points = tonumber(points) or 0;
			if ( points == 0 ) then
				pointString:SetText("");
				return;
			end
			if ( points < 100 ) then
				pointString:SetFontObject(normalFont);
			else
				pointString:SetFontObject(smallFont);
			end
			pointString:SetText(points);
		end;
	end

	_G[UIName("AchievementShield_Saturate")] = SaturateAchievementShield;
	_G[UIName("AchievementShield_Desaturate")] = DesaturateAchievementShield;

	PatchComparisonShieldDisplayFunction();
	PatchComparisonShieldButtonFunctions();

	if _G[UIName("AchievementShield_OnLoad")] and not achievementShieldOnLoadPatched then
		local originalAchievementShieldOnLoad = _G[UIName("AchievementShield_OnLoad")];
		_G[UIName("AchievementShield_OnLoad")] = function(self, ...)
			originalAchievementShieldOnLoad(self, ...);
			PatchAchievementShieldInstance(self, false);
		end;
		achievementShieldOnLoadPatched = true;
	end

	if AchievementsFrameAchievements and AchievementsFrameAchievements.buttons then
		for _, button in ipairs(AchievementsFrameAchievements.buttons) do
			if button.shield then
				PatchAchievementShieldInstance(button.shield, button.completed == true);
			end
		end
	end

	PatchVisibleComparisonShields();
end

local function PatchedAchievementButton_UpdatePlusMinusTexture(button)
	local id = button and button.id;
	if ( not id or not button.plusMinus ) then
		return;
	end

	local display = false;
	if ( API.GetAchievementNumCriteria(id) ~= 0 ) then
		display = true;
	elseif ( API.GetPreviousAchievement(id) and button.completed ) then
		display = true;
	end

	if ( display ) then
		button.plusMinus:Show();
		button.plusMinus:SetTexture(button.collapsed and "Interface\\Buttons\\UI-PlusButton-Up" or "Interface\\Buttons\\UI-MinusButton-Up");
		button.plusMinus:SetTexCoord(0, 1, 0, 1);
		if ( button.saturated ) then
			button.plusMinus:SetVertexColor(1, 1, 1, 1);
		else
			button.plusMinus:SetVertexColor(.65, .65, .65, 1);
		end
	else
		button.plusMinus:Hide();
	end
end

local function ApplyAchievementPlusMinusTexturePatch()
	if not _G[UIName("AchievementButton_UpdatePlusMinusTexture")] then
		return;
	end

	_G[UIName("AchievementButton_UpdatePlusMinusTexture")] = PatchedAchievementButton_UpdatePlusMinusTexture;
	if AchievementsFrameAchievements and AchievementsFrameAchievements.buttons then
		for _, button in ipairs(AchievementsFrameAchievements.buttons) do
			if button.plusMinus then
				_G[UIName("AchievementButton_UpdatePlusMinusTexture")](button);
			end
		end
	end
end

local function InvalidateAchievementStatsUICache()
	statsUICacheVersion = statsUICacheVersion + 1;
	statsUIDisplayCache.category = nil;
	statsUIDisplayCache.version = nil;
	comparisonStatsUIDisplayCache.category = nil;
	comparisonStatsUIDisplayCache.version = nil;
	if _G[UIName("achievementFunctions")] then
		_G[UIName("achievementFunctions")].lastCategory = nil;
	end
end

local function PatchedAchievementFrameCategories_GetCategoryList(categories)
	local cats = _G[UIName("achievementFunctions")].categoryAccessor();

	for i in next, categories do
		categories[i] = nil;
	end
	tinsert(categories, { ["id"] = "summary" });

	local topLevelCategories = {};
	local childrenByParent = {};
	for i, id in ipairs(cats) do
		local _, parent = API.GetCategoryInfo(id);
		if ( parent == -1 ) then
			tinsert(topLevelCategories, id);
		else
			childrenByParent[parent] = childrenByParent[parent] or {};
			tinsert(childrenByParent[parent], id);
		end
	end

	local function AddCategory(id, parentID, hidden)
		local category = { ["id"] = id };
		if ( parentID ) then
			category.parent = parentID;
			category.hidden = hidden;
		end
		tinsert(categories, category);

		local children = childrenByParent[id];
		if ( not children ) then
			return;
		end

		if ( not parentID ) then
			category.parent = true;
			category.collapsed = true;
		end

		for i, childID in ipairs(children) do
			AddCategory(childID, id, true);
		end
	end

	for i, id in ipairs(topLevelCategories) do
		AddCategory(id);
	end
end

local function ApplyAchievementCategoryListPatch()
	if not AchievementsFrameCategories_GetCategoryList then
		return;
	end

	AchievementsFrameCategories_GetCategoryList = PatchedAchievementFrameCategories_GetCategoryList;

	if _G[UIName("ACHIEVEMENTUI_CATEGORIES")] and _G[UIName("achievementFunctions")] and _G[UIName("achievementFunctions")].categoryAccessor then
		AchievementsFrameCategories_GetCategoryList(_G[UIName("ACHIEVEMENTUI_CATEGORIES")]);
		InvalidateAchievementStatsUICache();
		if AchievementsFrameCategories_Update and AchievementsFrameCategoriesContainer and AchievementsFrameCategoriesContainer.buttons then
			AchievementsFrameCategories_Update();
		end
		if AchievementsFrameStats and AchievementsFrameStats:IsShown() and AchievementsFrameStats_Update and AchievementsFrameStatsContainer and AchievementsFrameStatsContainer.buttons then
			AchievementsFrameStats_Update();
		end
	end
end

local function AddCachedStatisticRow(rows, statisticID, quantity)
	local data = Private.data;
	local achievement = data and data.achievements and data.achievements[statisticID];
	tinsert(rows, {
		id = statisticID,
		name = (achievement and achievement.name) or "",
		quantity = quantity or "--",
	});
end

local function AddCachedStatisticRows(rows, categoryID)
	local numStats = API.GetCategoryNumAchievements(categoryID) or 0;
	for index = 1, numStats do
		local quantity, skip, statisticID = API.GetStatistic(categoryID, index);
		if ( not skip and statisticID ) then
			AddCachedStatisticRow(rows, statisticID, quantity);
		end
	end
end

local function BuildStatsChildrenByParent()
	local childrenByParent = {};
	for _, category in ipairs(_G[UIName("ACHIEVEMENTUI_CATEGORIES")] or {}) do
		if type(category.id) == "number" and type(category.parent) == "number" then
			childrenByParent[category.parent] = childrenByParent[category.parent] or {};
			tinsert(childrenByParent[category.parent], category.id);
		end
	end
	return childrenByParent;
end

local function BuildCachedStatsRows(categoryID)
	local rows = statsUIDisplayCache.rows;
	for index in next, rows do
		rows[index] = nil;
	end

	local childrenByParent = BuildStatsChildrenByParent();
	local seenCategories = {};
	local function AddCategoryRows(id)
		if seenCategories[id] then
			return;
		end
		seenCategories[id] = true;
		tinsert(rows, { id = id, header = true });
		AddCachedStatisticRows(rows, id);

		for _, childID in ipairs(childrenByParent[id] or {}) do
			AddCategoryRows(childID);
		end
	end

	AddCategoryRows(categoryID);
	statsUIDisplayCache.category = categoryID;
	statsUIDisplayCache.version = statsUICacheVersion;
	if _G[UIName("achievementFunctions")] then
		_G[UIName("achievementFunctions")].lastCategory = categoryID;
	end
	return rows;
end

local function DisplayCachedStatistic(button, row, colorIndex)
	button.id = row.id;
	button:SetText(row.name or "");
	button.background:Show();
	if ( mod(colorIndex, 2) == 1 ) then
		button.background:SetTexCoord(0, 1, 0.1875, 0.3671875);
		button.background:SetBlendMode("BLEND");
		button.background:SetAlpha(1.0);
		button:SetHeight(24);
	else
		button.background:SetTexCoord(0, 1, 0.375, 0.5390625);
		button.background:SetBlendMode("ADD");
		button.background:SetAlpha(0.5);
		button:SetHeight(24);
	end
	button.value:SetText(row.quantity or "--");
	button.title:Hide();
	button.left:Hide();
	button.middle:Hide();
	button.right:Hide();
	button.isHeader = false;
end

local function PatchedAchievementFrameStats_Update()
	if not _G[UIName("achievementFunctions")] or not AchievementsFrameStatsContainer or not AchievementsFrameStatsContainer.buttons then
		return;
	end

	local category = _G[UIName("achievementFunctions")].selectedCategory;
	if category == "summary" then
		category = _G[UIName("ACHIEVEMENT_COMPARISON_STATS_SUMMARY_ID")];
		_G[UIName("achievementFunctions")].selectedCategory = category;
	end
	local rows = statsUIDisplayCache.rows;
	if statsUIDisplayCache.category ~= category or statsUIDisplayCache.version ~= statsUICacheVersion then
		rows = BuildCachedStatsRows(category);
	end

	local scrollFrame = AchievementsFrameStatsContainer;
	local offset = HybridScrollFrame_GetOffset(scrollFrame);
	local buttons = scrollFrame.buttons;
	local numButtons = #buttons;
	local statHeight = 24;
	local statCount = #rows;
	local totalHeight = statCount * statHeight;
	local displayedHeight = numButtons * statHeight;

	for index = 1, numButtons do
		local button = buttons[index];
		local rowIndex = offset + index;
		local row = rows[rowIndex];
		if row then
			if row.header then
				AchievementsFrameStats_SetHeader(button, row.id);
			else
				DisplayCachedStatistic(button, row, rowIndex);
			end
			button:Show();
		else
			button:Hide();
		end
	end

	HybridScrollFrame_Update(scrollFrame, totalHeight, displayedHeight);
end

local function ApplyAchievementStatsUIPatch()
	if not AchievementsFrameStats_Update or not AchievementsFrameStats_SetHeader then
		return;
	end

	AchievementsFrameStats_Update = PatchedAchievementFrameStats_Update;
	if AchievementsFrameStatsContainer then
		AchievementsFrameStatsContainer.update = PatchedAchievementFrameStats_Update;
	end

	if not achievementStatsUIPatched and AchievementsFrameStats_OnEvent then
		originalAchievementFrameStatsOnEvent = AchievementsFrameStats_OnEvent;
		AchievementsFrameStats_OnEvent = function(self, event, ...)
			if event == "CRITERIA_UPDATE" then
				InvalidateAchievementStatsUICache();
			end
			return originalAchievementFrameStatsOnEvent(self, event, ...);
		end;
		achievementStatsUIPatched = true;
	end
end

local function AddComparisonStatisticRow(rows, statisticID, quantity, friendQuantity)
	local data = Private.data;
	local achievement = data and data.achievements and data.achievements[statisticID];
	tinsert(rows, {
		id = statisticID,
		name = (achievement and achievement.name) or "",
		quantity = quantity or "--",
		friendQuantity = friendQuantity or "--",
	});
end

local function AddComparisonStatisticRows(rows, categoryID)
	local numStats = API.GetCategoryNumAchievements(categoryID) or 0;
	for statIndex = 1, numStats do
		local quantity, skip, statisticID = API.GetStatistic(categoryID, statIndex);
		if ( not skip and statisticID ) then
			local friendQuantity = API.GetComparisonStatistic(statisticID);
			AddComparisonStatisticRow(rows, statisticID, quantity, friendQuantity);
		end
	end
end

local function BuildComparisonStatsRows(categoryID)
	local rows = comparisonStatsUIDisplayCache.rows;
	for rowIndex in next, rows do
		rows[rowIndex] = nil;
	end

	local childrenByParent = BuildStatsChildrenByParent();
	local seenCategories = {};
	local function AddCategoryRows(currentCategoryID)
		if seenCategories[currentCategoryID] then
			return;
		end
		seenCategories[currentCategoryID] = true;
		tinsert(rows, { id = currentCategoryID, header = true });
		AddComparisonStatisticRows(rows, currentCategoryID);

		for _, childCategoryID in ipairs(childrenByParent[currentCategoryID] or {}) do
			AddCategoryRows(childCategoryID);
		end
	end

	AddCategoryRows(categoryID);
	comparisonStatsUIDisplayCache.category = categoryID;
	comparisonStatsUIDisplayCache.version = statsUICacheVersion;
	return rows;
end

local function DisplayCachedComparisonStatistic(button, row, colorIndex)
	button.id = row.id;
	button.background:Show();
	if ( mod(colorIndex, 2) == 1 ) then
		button.background:SetTexCoord(0, 1, 0.1875, 0.3671875);
		button.background:SetBlendMode("BLEND");
		button.background:SetAlpha(1.0);
		button:SetHeight(24);
	else
		button.background:SetTexCoord(0, 1, 0.375, 0.5390625);
		button.background:SetBlendMode("ADD");
		button.background:SetAlpha(0.5);
		button:SetHeight(24);
	end

	local friendQuantity = row.friendQuantity or "--";
	button.value:SetText(row.quantity or "--");
	button.text:SetText(friendQuantity);
	local width = button.text:GetStringWidth();
	if ( width > button.friendValue:GetWidth() ) then
		button.friendValue:SetFontObject("AchievementFont_Small");
		button.mouseover:Show();
		button.mouseover.tooltip = friendQuantity;
	else
		button.friendValue:SetFontObject("GameFontHighlightRight");
		button.mouseover:Hide();
		button.mouseover.tooltip = nil;
	end

	button.text:SetText(row.name or "");
	button.friendValue:SetText(friendQuantity);
	button.title:Hide();
	button.left:Hide();
	button.middle:Hide();
	button.right:Hide();
	button.left2:Hide();
	button.middle2:Hide();
	button.right2:Hide();
	button.isHeader = false;
end

local function PatchedAchievementFrameComparison_UpdateStats()
	if not _G[UIName("achievementFunctions")] or not AchievementsFrameComparisonStatsContainer or not AchievementsFrameComparisonStatsContainer.buttons then
		return;
	end

	local category = _G[UIName("achievementFunctions")].selectedCategory;
	if category == "summary" then
		category = _G[UIName("ACHIEVEMENT_COMPARISON_STATS_SUMMARY_ID")];
		_G[UIName("achievementFunctions")].selectedCategory = category;
	end

	local rows = comparisonStatsUIDisplayCache.rows;
	if comparisonStatsUIDisplayCache.category ~= category or comparisonStatsUIDisplayCache.version ~= statsUICacheVersion then
		rows = BuildComparisonStatsRows(category);
	end

	local scrollFrame = AchievementsFrameComparisonStatsContainer;
	local offset = HybridScrollFrame_GetOffset(scrollFrame);
	local buttons = scrollFrame.buttons;
	local numButtons = #buttons;
	local statHeight = 24;
	local statCount = #rows;
	local totalHeight = statCount * statHeight;
	local displayedHeight = numButtons * statHeight;

	for buttonIndex = 1, numButtons do
		local button = buttons[buttonIndex];
		local rowIndex = offset + buttonIndex;
		local row = rows[rowIndex];
		if row then
			if row.header then
				AchievementsFrameComparisonStats_SetHeader(button, row.id);
			else
				DisplayCachedComparisonStatistic(button, row, rowIndex);
			end
			button:Show();
		else
			button:Hide();
		end
	end

	HybridScrollFrame_Update(scrollFrame, totalHeight, displayedHeight);
end

local function GetSelectedComparisonAchievementCategory()
	if not _G[UIName("achievementFunctions")] or _G[UIName("achievementFunctions")] ~= _G[UIName("COMPARISON_ACHIEVEMENT_FUNCTIONS")] then
		return nil;
	end

	local category = _G[UIName("achievementFunctions")].selectedCategory;
	if not category or category == "summary" or category == _G[UIName("ACHIEVEMENT_COMPARISON_STATS_SUMMARY_ID")] then
		return _G[UIName("ACHIEVEMENT_COMPARISON_SUMMARY_ID")];
	end
	return category;
end

local function RefreshComparisonAchievementStatusBars()
	if type(AchievementsFrameComparison_UpdateStatusBars) ~= "function" then
		return;
	end

	local category = GetSelectedComparisonAchievementCategory();
	if category then
		AchievementsFrameComparison_UpdateStatusBars(category);
	end
end

local function ApplyAchievementComparisonUIPatch()
	if achievementComparisonUIPatched or type(AchievementsFrameComparison_UpdateStats) ~= "function" then
		return;
	end

	AchievementsFrameComparison_UpdateStats = PatchedAchievementFrameComparison_UpdateStats;
	if AchievementsFrameComparisonStatsContainer then
		AchievementsFrameComparisonStatsContainer.update = PatchedAchievementFrameComparison_UpdateStats;
	end

	if type(AchievementsFrameComparison_ForceUpdate) == "function" then
		local originalAchievementFrameComparisonForceUpdate = AchievementsFrameComparison_ForceUpdate;
		AchievementsFrameComparison_ForceUpdate = function(...)
			RefreshComparisonAchievementStatusBars();
			return originalAchievementFrameComparisonForceUpdate(...);
		end;
	end

	achievementComparisonUIPatched = true;
end

local function MarkAchievementCriteriaUIDirty()
	if AchievementsFrameAchievements then
		AchievementsFrameAchievements.criteriaDirty = true;
	end
	if AchievementsFrameAchievementsObjectives then
		AchievementsFrameAchievementsObjectives.id = nil;
	end
end

local function RefreshAchievementCriteriaUIIfDirty()
	if AchievementsFrameAchievements and AchievementsFrameAchievements.criteriaDirty then
		AchievementsFrameAchievements.criteriaDirty = nil;
		if AchievementsFrameAchievements_ForceUpdate then
			AchievementsFrameAchievements_ForceUpdate();
		end
	end
end

local function ApplyAchievementCriteriaRefreshUIPatch()
	if achievementCriteriaRefreshUIPatched or not AchievementsFrameAchievements_OnShow or not AchievementsFrameAchievements_OnEvent then
		return;
	end

	local originalAchievementsOnShow = AchievementsFrameAchievements_OnShow;
	AchievementsFrameAchievements_OnShow = function(...)
		originalAchievementsOnShow(...);
		RefreshAchievementCriteriaUIIfDirty();
	end;

	local originalAchievementsOnEvent = AchievementsFrameAchievements_OnEvent;
	AchievementsFrameAchievements_OnEvent = function(self, event, ...)
		originalAchievementsOnEvent(self, event, ...);
		if (event == "CRITERIA_UPDATE" or event == "ACHIEVEMENT_EARNED") and self and self.IsVisible and not self:IsVisible() then
			MarkAchievementCriteriaUIDirty();
		end
	end;

	achievementCriteriaRefreshUIPatched = true;
end

local function ApplyAchievementSummaryStatisticSelectionPatch()
	if achievementSummaryStatisticSelectionPatched or type(_G[UIName("AchievementFrame_SelectSummaryStatistic")]) ~= "function" then
		return;
	end

	local originalSelectSummaryStatistic = _G[UIName("AchievementFrame_SelectSummaryStatistic")];
	_G[UIName("AchievementFrame_SelectSummaryStatistic")] = function(...)
		local ok, result = pcall(originalSelectSummaryStatistic, ...);
		if not ok then
			if Private.DebugMessage then
				Private.DebugMessage("Summary statistic selection failed: " .. tostring(result), "summary-stat-selection-failed");
			end
			return nil;
		end
		return result;
	end;

	achievementSummaryStatisticSelectionPatched = true;
end

local function DisplaySummaryAchievement(button, achievementID, incompleteTooltip)
	local id, name, points, completed, month, day, year, description, flags, icon = API.GetAchievementInfo(achievementID);
	if not id then
		return false;
	end

	points = tonumber(points) or 0;
	button.label:SetText(name or "");
	button.description:SetText(description or "");
	_G[UIName("AchievementShield_SetPoints")](points, button.shield.points, GameFontNormal, GameFontNormalSmall);
	if ( points > 0 ) then
		button.shield.icon:SetTexture([[Interface\AchievementFrame\UI-Achievement-Shields]]);
	else
		button.shield.icon:SetTexture([[Interface\AchievementFrame\UI-Achievement-Shields-NoPoints]]);
	end
	button.icon.texture:SetTexture(icon or Private.DEFAULT_ACHIEVEMENT_ICON);
	button.id = id;

	if ( completed and month and day and year ) then
		button.dateCompleted:SetText(string.format(SHORTDATE, day, month, year));
	else
		button.dateCompleted:SetText("");
	end

	button.tooltipTitle = incompleteTooltip and SUMMARY_ACHIEVEMENT_INCOMPLETE or nil;
	button.tooltip = incompleteTooltip and SUMMARY_ACHIEVEMENT_INCOMPLETE_TEXT or nil;
	button:Show();
	return true, completed;
end

local function PatchedAchievementFrameSummary_UpdateAchievements(...)
	local numAchievements = select("#", ...);
	local buttons = AchievementsFrameSummaryAchievements.buttons;
	local button, anchorTo, achievementID;
	local defaultAchievementCount = 1;

	for i=1, _G[UIName("ACHIEVEMENTUI_MAX_SUMMARY_ACHIEVEMENTS")] do
		if ( buttons ) then
			button = buttons[i];
		end
		if ( not button ) then
			button = CreateFrame("Button", "AchievementsFrameSummaryAchievement"..i, AchievementsFrameSummaryAchievements, UIName("SummaryAchievementTemplate"));
			if ( i == 1 ) then
				button:SetPoint("TOPLEFT",AchievementsFrameSummaryAchievementsHeader, "BOTTOMLEFT", 18, 2 );
				button:SetPoint("TOPRIGHT",AchievementsFrameSummaryAchievementsHeader, "BOTTOMRIGHT", -18, 2 );
			else
				anchorTo = _G["AchievementsFrameSummaryAchievement"..i-1];
				button:SetPoint("TOPLEFT",anchorTo, "BOTTOMLEFT", 0, 3 );
				button:SetPoint("TOPRIGHT",anchorTo, "BOTTOMRIGHT", 0, 3 );
			end
			if ( not buttons ) then
				buttons = AchievementsFrameSummaryAchievements.buttons;
			end
			AchievementsFrameSummary_LocalizeButton(button);
		end;

		if ( i <= numAchievements ) then
			achievementID = select(i, ...);
			if DisplaySummaryAchievement(button, achievementID, false) then
				button:Saturate();
			else
				button:Hide();
			end
		else
			button:Hide();
			for j=defaultAchievementCount, _G[UIName("ACHIEVEMENTUI_MAX_SUMMARY_ACHIEVEMENTS")] do
				achievementID = _G[UIName("ACHIEVEMENTUI_DEFAULTSUMMARYACHIEVEMENTS")] and _G[UIName("ACHIEVEMENTUI_DEFAULTSUMMARYACHIEVEMENTS")][defaultAchievementCount];
				if ( not achievementID ) then
					break;
				end
				local displayed, completed = DisplaySummaryAchievement(button, achievementID, true);
				defaultAchievementCount = defaultAchievementCount+1;
				if ( displayed and not completed ) then
					button:Desaturate();
					break;
				end
			end
		end
	end
end

local function PatchedAchievementFrameSummary_Update(isCompare)
	AchievementsFrameSummaryCategoriesStatusBar_Update();
	if Achievements.GetSuggestedAchievements then
		_G[UIName("ACHIEVEMENTUI_DEFAULTSUMMARYACHIEVEMENTS")] = Achievements.GetSuggestedAchievements();
	end
	AchievementsFrameSummary_UpdateAchievements(API.GetLatestCompletedAchievements());
end

local function ApplyAchievementSummaryUIPatch()
	ApplyAchievementCriteriaRefreshUIPatch();
	ApplyAchievementSummaryStatisticSelectionPatch();

	if not AchievementsFrameSummary_Update or not AchievementsFrameSummary_UpdateAchievements or not AchievementsFrameSummaryCategoriesStatusBar_Update then
		return;
	end

	AchievementsFrameSummary_Update = PatchedAchievementFrameSummary_Update;
	AchievementsFrameSummary_UpdateAchievements = PatchedAchievementFrameSummary_UpdateAchievements;
	achievementSummaryUIPatched = true;
end

local function LoadNativeAchievementUI()
	if IsInCombatLockdown() and not _G[UIName("AchievementFrame_ToggleAchievementFrame")] then
		nativeAchievementUILoadReason = "IN_COMBAT_LOCKDOWN";
		return false, nativeAchievementUILoadReason;
	end

	EnsureAchievementMicroButton();
	ApplyAchievementShieldTexturePatch();
	ApplyAchievementPlusMinusTexturePatch();
	ApplyAchievementCategoryListPatch();
	ApplyAchievementStatsUIPatch();
	ApplyAchievementSummaryUIPatch();
	ApplyAchievementComparisonUIPatch();

	if _G[UIName("AchievementFrame_ToggleAchievementFrame")] then
		nativeAchievementUILoadReason = nil;
		return true;
	end

	-- The achievement UI is bundled with this addon on every supported client;
	-- the native Blizzard_AchievementUI addon must never be loaded (see the
	-- ADDON_LOADED watchdog in AchievementsBootstrap.lua).
	nativeAchievementUILoadReason = "BUNDLED_ACHIEVEMENTUI_NOT_LOADED";
	return false, nativeAchievementUILoadReason;
end

function Achievements.AchievementFrame_LoadUI()
	if IsInCombatLockdown() and not _G[UIName("AchievementFrame_ToggleAchievementFrame")] then
		nativeAchievementUILoadReason = "IN_COMBAT_LOCKDOWN";
		return false, nativeAchievementUILoadReason;
	end

	EnsureAchievementMicroButton();
	ApplyAchievementShieldTexturePatch();
	ApplyAchievementPlusMinusTexturePatch();
	ApplyAchievementCategoryListPatch();
	ApplyAchievementStatsUIPatch();
	ApplyAchievementSummaryUIPatch();
	ApplyAchievementComparisonUIPatch();
	if _G[UIName("AchievementFrame_ToggleAchievementFrame")] then
		return true;
	end

	local loaded, reason = LoadNativeAchievementUI();
	ApplyAchievementShieldTexturePatch();
	ApplyAchievementPlusMinusTexturePatch();
	ApplyAchievementCategoryListPatch();
	ApplyAchievementStatsUIPatch();
	ApplyAchievementSummaryUIPatch();
	ApplyAchievementComparisonUIPatch();
	return loaded, reason;
end

function Achievements.ToggleAchievementFrame(showStats)
	if IsInCombatLockdown() and not (AchievementsFrame and AchievementsFrame:IsShown()) then
		UIErrorsFrame:OnEvent("UI_ERROR_MESSAGE", 525, ERR_NOT_IN_COMBAT)
		-- PrintMessage("Achievements: the achievement frame cannot be opened while in combat.");
		return;
	end

	EnsureAchievementMicroButton();
	if not _G[UIName("AchievementFrame_ToggleAchievementFrame")] then
		Achievements.AchievementFrame_LoadUI();
	end

	if _G[UIName("AchievementFrame_ToggleAchievementFrame")] then
		ApplyAchievementShieldTexturePatch();
		ApplyAchievementPlusMinusTexturePatch();
		ApplyAchievementCategoryListPatch();
		ApplyAchievementStatsUIPatch();
		ApplyAchievementSummaryUIPatch();
		ApplyAchievementComparisonUIPatch();
		_G[UIName("AchievementFrame_ToggleAchievementFrame")](showStats);
		Achievements.AchievementMicroButton_Update();
		ApplyAchievementShieldTexturePatch();
		ApplyAchievementPlusMinusTexturePatch();
		ApplyAchievementCategoryListPatch();
		ApplyAchievementStatsUIPatch();
		ApplyAchievementSummaryUIPatch();
		ApplyAchievementComparisonUIPatch();
	elseif nativeAchievementUILoadReason then
		PrintMessage("Achievements: the achievement UI did not load (" .. tostring(nativeAchievementUILoadReason) .. ").");
	end
end

function Achievements.AchievementMicroButton_Update()
	if IsInCombatLockdown() then
		return;
	end

	if FOREVER then
		if foreverButton then
			local pushed = AchievementsFrame and AchievementsFrame:IsShown();
			foreverButton:SetButtonState(pushed and "PUSHED" or "NORMAL", pushed);
			foreverButton.Background:SetAtlas(pushed and "UI-HUD-MicroMenu-ButtonBG-Down" or "UI-HUD-MicroMenu-ButtonBG-Up", true);
		end
		return;
	end

	local button = AchievementMicroButton;
	if not button or not button.SetButtonState then
		return;
	end

	-- On clients with a native achievement micro button (TBC), the secure
	-- UpdateMicroButtons() disables the button when the NATIVE achievement list
	-- is empty (native HasCompletedAnyAchievement()/CanShowAchievementUI() are
	-- authoritative there since 1.0.6), leaving it faded at 0.5 alpha and
	-- unclickable. The addon supplies its own achievements, so re-enable it.
	if button.IsEnabled and button.Enable and not button:IsEnabled() then
		button:Enable();
	end

	LayoutLegacyAchievementMicroButton(button);

	if AchievementsFrame and AchievementsFrame:IsShown() then
		button:SetButtonState("PUSHED", true);
	else
		button:SetButtonState("NORMAL");
	end

	if achievementMicroButtonInserted and MicroMenu and MicroMenu.Layout then
		MicroMenu:MarkDirty();
		MicroMenu:Layout();
	end
end

Achievements.loadNativeAchievementUI = LoadNativeAchievementUI;
Achievements.ensureAchievementMicroButton = EnsureAchievementMicroButton;
Achievements.hookUpdateMicroButtons = HookUpdateMicroButtons;
Achievements.applyAchievementShieldTexturePatch = ApplyAchievementShieldTexturePatch;
Achievements.applyAchievementPlusMinusTexturePatch = ApplyAchievementPlusMinusTexturePatch;
Achievements.applyAchievementCategoryListPatch = ApplyAchievementCategoryListPatch;
Achievements.applyAchievementStatsUIPatch = ApplyAchievementStatsUIPatch;
Achievements.applyAchievementSummaryUIPatch = ApplyAchievementSummaryUIPatch;
Achievements.applyAchievementComparisonUIPatch = ApplyAchievementComparisonUIPatch;
Achievements.applyAchievementCriteriaRefreshUIPatch = ApplyAchievementCriteriaRefreshUIPatch;
Achievements.invalidateAchievementStatsUICache = InvalidateAchievementStatsUICache;
