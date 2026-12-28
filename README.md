# Achievements

Track achievements and statistics in **Classic Era, TBC Anniversary and WoW Forever**. Pin a goal beside your quests, compare progress with a friend and choose a title when you earn it. Type `/ach` to open the achievement window.

![Achievements window with categories and character progress](https://raw.githubusercontent.com/Deathwing/Achievements/main/Gallery/Achievements.png)

## Quick start

1. Open the window with the micro button, `/ach` or **Y**. On WoW Forever use **Shift-Y** to leave Blizzard's own shortcut available.
2. Pick an unfinished achievement. Use the same modifier you use to track quests to pin it on screen.
3. Right-click a friendly player running the addon and choose **Compare Achievements**.
4. Open **Statistics** with **Shift-Y** on Era and TBC or **Ctrl-Y** on Forever.

## Installation

The [CurseForge download](https://www.curseforge.com/wow/addons/achievements-addon) includes the data in one addon folder. [Wago](https://addons.wago.io/addons/achievements) and [WoWInterface](https://www.wowinterface.com/downloads/info27169-Achievements.html) include it in a separate folder. [Achievements Data](https://www.curseforge.com/wow/addons/achievements-data) lets you update the data between addon releases. The newer copy wins.

For a manual install, choose one option from [GitHub Releases](https://github.com/Deathwing/Achievements/releases).

- **One folder** — `Achievements_Embedded.zip`.
- **Separate folders in one download** — `Achievements_Bundled.zip`.
- **Separate downloads** — install both `Achievements.zip` and `AchievementsData.zip`.

Extract the folders into your client's `Interface/AddOns` directory and restart the game.

## Supported clients and languages

- **Classic Era** has 383 achievements and 177 statistics.
- **TBC Anniversary** has 643 achievements and 254 statistics.
- **WoW Forever** has 383 achievements and 191 statistics. The addon runs alongside Blizzard's window. Forever-only quests do not count toward zone quest achievements yet. The addon cannot track killing blows, largest hits or heals, healing received, longest falls, resurrections, arena rank or PvP rank there.

Your progress stays separate from Retail achievements. The addon can credit some goals from your current character state. For others, you need to play with the addon enabled so it can see the event.

Achievement text is available in English, German, Spanish, French, Korean, Brazilian Portuguese, Russian, Simplified Chinese and Traditional Chinese. Use `/ach locale` to check your current language and see the available codes.

## Features

### Progress and statistics

Compare completed goals with the statistics on the next tab. Track incomplete goals beside your quests while you play.

![Character statistics in the Statistics tab](https://raw.githubusercontent.com/Deathwing/Achievements/main/Gallery/Statistics.png)

![Tracked achievements beside the quest tracker](https://raw.githubusercontent.com/Deathwing/Achievements/main/Gallery/ObjectiveTracker.png)

### Announcements and chat links

When you earn an achievement, a notification appears on screen. Nearby players and guildmates running the addon can see the announcement in chat. Shift-click an achievement with a chat box open to share a link.

![Achievement earned notification](https://raw.githubusercontent.com/Deathwing/Achievements/main/Gallery/AchievementEarned.png)

![Achievement announcement in chat](https://raw.githubusercontent.com/Deathwing/Achievements/main/Gallery/AchievementChat.png)

![Achievement details opened from a chat link](https://raw.githubusercontent.com/Deathwing/Achievements/main/Gallery/AchievementLinkClicked.png)

### Titles and comparisons

Pick an earned title in the Character frame or with `/ach-title`. Nearby addon users can see it. You can also save a snapshot of another player's achievements for later comparison. Both players need the addon for shared titles, comparisons and snapshots.

![Earned titles in the Character frame](https://raw.githubusercontent.com/Deathwing/Achievements/main/Gallery/TItleSelection.png)

## Commands

- `/ach` opens or closes the window.
- `/ach-compare <name>` compares achievements and statistics.
- `/ach-fetch` requests snapshots from other addon users. Use `/ach-fetch player <name>` for one player, `/ach-fetch show` to review snapshots and `/ach-fetch clear` to clear them.
- `/ach-title` lists earned titles. Use `/ach-title <number>` to select one or `/ach-title none` to remove it.
- `/ach locale <code>` changes the achievement language and reloads the interface. Use `/ach locale auto` to follow the game language again.
- `/ach versions` shows the installed addon and data versions. `/ach update` shows download links.
- `/ach changelog` reopens the in-game release notes.

## Help and feedback

Join [Discord](https://discord.gg/TrJFGcah7z) for help or suggestions. Include your client and the output of `/ach versions` when reporting a problem.

[Changelog](https://github.com/Deathwing/Achievements/blob/main/CHANGELOG.md) · [Source code](https://github.com/Deathwing/Achievements) · [Achievements Data](https://www.curseforge.com/wow/addons/achievements-data)

## Related addons

[Mount Route Planner](https://www.curseforge.com/wow/addons/mount-route-planner) plans a route for missing mounts and toys. [Deathlog](https://www.curseforge.com/wow/addons/deathlog) shows Hardcore deaths and dangerous areas.
