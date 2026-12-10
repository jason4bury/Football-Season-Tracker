<p align="center">
  <img src="assets/Football-Season-Tracker.png" alt="Football Season Tracker icon" width="128">
</p>

# Football Season Tracker

Keep a football team's fixtures, results, crowds and league position, season by season.

![Version](https://img.shields.io/badge/version-v1.00-blue) ![Platform](https://img.shields.io/badge/platform-Windows-0078D6) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![Licence](https://img.shields.io/badge/licence-MIT-green) ![Last commit](https://img.shields.io/github/last-commit/jason4bury/Football-Season-Tracker)

## ✨ Features

Football Season Tracker is a PowerShell/WPF tool that keeps a football team's season in one place: the fixtures as they come out, then the scores, the crowds and where the team was in the league after each game. It works out the rest for you, and keeps every season so you can look back.

- **Seasons**: a season for the team you follow and its league, with the teams in the league, promotion and relegation places and points for a win. A new season starts with the same team and league.
- **Matches**: the date, kick-off, home or away, opponents, competition, score (with a note for extra time or penalties), crowd, league position after the game, goalscorers and a match report. Postponed games are marked. **Save, add another** puts a whole fixture list in quickly.
- **League record**: played, won, drawn, lost, goals for and against, goal difference and points, for all league games, home and away. Cup games and friendlies are kept and counted under All competitions.
- **League position chart**: where the team stood after every league game, with the promotion and relegation places shaded. Hover over a dot for the game, click it to pick the game.
- **League table**: paste a table from a website or spreadsheet, import a CSV or Excel file, or type it. Your team is picked out and the promotion and relegation places are marked. Each table is kept by its "As at" date (a line such as As at 6/12/2026 in the file fills it in), so you can look back at earlier weeks. **Fill my row from my results** puts in your team's numbers from your own league matches.
- **Form, crowds, scorers and records**: the last six results, home and away average crowds with the biggest and smallest, top scorers added up from the scorers you type (Smith 2, Jones (pen), og), and records such as the biggest win, heaviest defeat and longest unbeaten run.
- **Next match banner**: the next game when it's within a week, the last result, and any games played with no score put in yet.
- **Tabs, find and competitions**: All matches, Results, Still to play, Home and Away; find (with Clear) looks in opponents, competitions, scorers and notes; pick one competition.
- **Import a fixture list**: from CSV, or Excel when it's installed. Columns are found by their headings (Date, KO, Venue, Opponent, Competition, Score, Att, Position, Scorers) or from what's in them; dates written as a day under a month heading, scores across three cells, and scores written home team first all work. You see what will be imported before anything changes.
- **Export**: the season as a spreadsheet (CSV, Excel-safe), as a page to read or print (with the record, chart, every match, crowds and scorers), and the fixtures still to play as a calendar file (.ics).
- **Backups**: everything in one zip, and Restore puts one back (keeping a copy of what you had).
- **Light, dark or the same as Windows**, slim scroll bars, Help (F1) and About.

## 🖼️ Screenshots

![Football Season Tracker main window](docs/screenshots/main-window.png)

## 📋 Requirements

- Windows 10 or 11.
- Windows PowerShell 5.1 (built into Windows) with .NET Framework 4.7.2 or later.

## 📦 Installation

1. Download `Football-Season-Tracker-v1.00.zip` from the [latest release](../../releases/latest) and unzip it wherever you like to keep it.
2. Double-click **Football Season Tracker.cmd** in the unzipped folder. It makes a **Football Season Tracker** shortcut there and in the Start menu, and starts the tool. From then on, use the shortcut, the Start menu or a pinned taskbar button.

Nothing is installed and no Windows settings are changed. The shortcut runs the script with PowerShell's execution policy bypassed for that run only.

**From the repo:** clone it and double-click **Start Football Season Tracker.cmd**.

### Why no exe

Home tools used to ship as PS2EXE exes, and antivirus programs (ESET among them) kept flagging those exes as generic trojans by mistake. A plain script and a shortcut give the same one-click start without the false alarms, and you can read exactly what runs.

### Build a release

Double-click **Build.cmd** in the repo folder. It reads `build.json`, checks every script for syntax errors and that `$script:AppVersion` matches the newest `CHANGELOG.md` entry (if the version lives in a file of its own, add `"VersionFile": "src\\<file>.ps1"` to `build.json`; that file can call it `$script:<Name>Version`), runs PSScriptAnalyzer if it's installed, copies the release files into `..\Builds\Football Season Tracker v<version>\`, zips that folder for the GitHub release, refreshes `..\Builds\Football Season Tracker.lnk` (what the Home Launcher starts) and scans the result with ESET's command-line scanner if it's installed.

## 🚀 Usage

1. Start Football Season Tracker (the shortcut, the Start menu, or **Football Season Tracker.cmd**).
2. Press **Season...**, **New season...** and give the season (such as 2026-27), the team and its league.
3. Press **Add match** (Ctrl+N) for each fixture, or **Import...** a fixture list from a spreadsheet (the Import menu also shows the CSV layout and an example file).
4. After each game, pick it and press **Change...** (or Enter) to put in the score, the crowd, the league position and the scorers.
5. The panel on the right shows the season so far. **Export...** saves a spreadsheet, a page to print or a calendar file, and **Backup...** now and then keeps a copy of everything.

### CSV layouts

Both kinds of file can be a CSV or an Excel workbook. Copies of these two are in the `examples` folder that comes with the app, and the **CSV layout** buttons in the app show them too.

**Fixtures and results** (**Import...**): one match a row, headings on the first row. Only Date and Opponent are needed, and the columns can be in any order.

```csv
Date,KO,H/A,Opponent,Competition,Score,W/D/L,Att,Position,Scorers,Notes
02/08/2026,15:00,H,Kestrel Park,League Two,2-1,W,"3,412",6,Smith 2,
16/08/2026,15:00,H,Brackley Vale,League Two,P-P,,,,,Waterlogged pitch
23/08/2026,15:00,A,Corrie Bridge,League Two,,,,,,
```

- **Score**: your team's goals first; `P-P` when postponed; empty until it's played. `For` and `Against` columns work too.
- **W/D/L** is optional; when it's there it checks which goals come first.
- **Att** is the crowd; put `"3,412"` in quotes or write `3412`.
- Other headings that work: Result or FT for Score, Crowd or Attendance for Att, Venue for H/A.

**League table** (**League table**, then **Import a file...**): one team a row, the columns in this order.

```csv
As at,06/12/2026
Pos,Team,P,W,D,L,F,A,GD,Pts
1,Kestrel Park,20,14,4,2,38,15,23,46
2,Hollins Athletic,20,13,4,3,33,17,16,43
3,Bury,20,12,5,3,35,18,17,41
```

- The **As at** row gives the table's date.
- The order counts, not the headings. Shorter rows such as `Pos,Team,P,Pts` work; GD and Pts are worked out when they're missing.
- Your team's name has to match the season's for your row to be picked out (Bury FC matches Bury).

## ⚙️ Configuration

**Where settings live:** everything Football Season Tracker stores is in `%APPDATA%\Football Season Tracker\`. It stays on your PC and is never inside the repo or the `Builds\` folder, so rebuilding or updating can't touch it. Nothing is sent anywhere.

- `seasons.json`: every season and its matches.
- `settings.json`: how far ahead the next match shows, the look, the season last open and where the window was.
- `Backups\`: what you had before a backup was put back.
- `Football Season Tracker.log`: anything that went wrong.

**Settings** has how many days ahead the next match shows at the top (7 to start with) and the look (Light, Dark or the same as Windows).

## 📝 Changelog

See [CHANGELOG.md](CHANGELOG.md).

## 📄 Licence

[MIT](LICENSE). Copyright (c) 2026 Jason Rhodes.

Created by Jason Rhodes, built with Claude (Anthropic).
