local Achievements = _G.Achievements;
local Changelog = {};
Achievements.Changelog = Changelog;

local VERSION = "1.2.5";
local TITLES = {
	deDE = "Neuerungen", esES = "Novedades", esMX = "Novedades", frFR = "Nouveautés",
	itIT = "Novità", koKR = "새로운 소식", ptBR = "Novidades", ruRU = "Что нового",
	zhCN = "更新内容", zhTW = "更新內容",
};
local NOTES = {
	"Use /ach changelog for release notes and /ach versions to check which data is active.",
	"Release notes and reminders appear one at a time while you rest out of combat.",
	"Daily quest totals and streaks in The Burning Crusade now follow the server reset.",
	"On WoW Forever, lost taps no longer count as kills. Looting a solo dungeon kill can confirm XP credit.",
	"Dungeon deaths on WoW Forever still count if you release or reload right away.",
	"Added support for WoW Forever 1.60.2.",
};
local frame, waiting;

local function CreateWindow()
	local window = CreateFrame("Frame", "AchievementsChangelogFrame", UIParent, "BackdropTemplate");
	window:SetSize(500, 300);
	window:SetPoint("CENTER");
	window:SetFrameStrata("DIALOG");
	window:SetClampedToScreen(true);
	window:SetMovable(true);
	window:EnableMouse(true);
	window:RegisterForDrag("LeftButton");
	window:SetScript("OnDragStart", window.StartMoving);
	window:SetScript("OnDragStop", window.StopMovingOrSizing);
	window:SetBackdrop({
		bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
		edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
		tile = true, tileSize = 32, edgeSize = 32,
		insets = { left = 11, right = 12, top = 12, bottom = 11 },
	});

	local close = CreateFrame("Button", nil, window, "UIPanelCloseButton");
	close:SetPoint("TOPRIGHT", -4, -4);
	local title = window:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge");
	title:SetPoint("TOP", 0, -23);
	title:SetText("Achievements — " .. (TITLES[GetLocale()] or "What's New"));
	local notes = window:CreateFontString(nil, "ARTWORK", "GameFontHighlight");
	notes:SetPoint("TOPLEFT", 26, -55);
	notes:SetPoint("RIGHT", window, "RIGHT", -26, 0);
	notes:SetJustifyH("LEFT");
	notes:SetSpacing(4);
	notes:SetText(VERSION .. "\n\n• " .. table.concat(NOTES, "\n\n• "));
	window:SetHeight(math.max(180, 85 + notes:GetStringHeight()));
	UISpecialFrames[#UISpecialFrames + 1] = "AchievementsChangelogFrame";
	return window;
end

function Changelog.IsShown()
	return frame ~= nil and frame:IsShown();
end

function Changelog.Show()
	frame = frame or CreateWindow();
	frame:Show();
	frame:Raise();
	if AchievementsDB then
		AchievementsDB.lastSeenChangelogVersion = VERSION;
	end
end

local function ShowWhenResting()
	waiting = nil;
	if not AchievementsDB or AchievementsDB.lastSeenChangelogVersion == VERSION then
		return;
	end
	if InCombatLockdown() or not IsResting() or Achievements.Update.IsAnyNoticeShown() then
		waiting = true;
		C_Timer.After(5, ShowWhenResting);
		return;
	end
	Changelog.Show();
end

function Changelog.CheckOnLogin()
	if not waiting and AchievementsDB and AchievementsDB.lastSeenChangelogVersion ~= VERSION then
		waiting = true;
		C_Timer.After(3, ShowWhenResting);
	end
end
