# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), with versions numbered
`<major>.<minor>` and a two-digit minor (v1.00, v1.01 ... v1.10) to match the release folder names.

## [Unreleased]

## [1.04] - 2026-12-27

### Changed
- **Help** has a new look, like Download Queue Board's: buttons along the top for each topic (Getting started, Matches, The season, Importing and More), a big title for the page, headings in the app's colour, and lists with bullets and numbers so the steps are easier to follow. The wording is the same, just grouped into pages.

## [1.03] - 2026-12-26

### Changed
- Easier-to-see scrollbars in the light look: the scrollbar handle is now a darker shade, so it stands out from the window behind it. The dark look is unchanged.

## [1.02] - 2026-12-26

### Fixed
- If some lines of a CSV file can't be read when importing, the app now writes a line about it in its log (the first three) instead of saying nothing. The import carries on as before.

## [1.01] - 2026-12-25
### Changed
- **Help** now names every button: Add a match and Import a fixture list... in the empty list, and Postponed (or called off).

## [1.00] - 2026-12-09
First release.

### Added
- Seasons for a team and its league (teams in the league, promotion and relegation places, points for a win).
- Matches with date, kick-off, home or away, opponents, competition, score and score note, postponed, crowd, league position after, goalscorers and notes; Save, add another for quick fixture lists.
- League record (all, home and away), all-competitions record, form (last six), league position chart with promotion and relegation places shaded, crowds, top scorers, records and how each competition went.
- League table: paste, import (CSV or Excel) or type it; your team picked out, promotion and relegation places marked, every table kept by its As at date, fill your row from your results; on the printable page too.
- CSV layout buttons in Import and League table, with example files (examples folder) and a CSV layouts section in Help and the README.
- Next match banner, tabs (All matches, Results, Still to play, Home, Away), find with Clear and a competition filter.
- Import a fixture list from CSV or Excel, with headings or without, month headings with day-only dates, three-cell scores and home-team-first scores (worked out from a won/lost column when there is one).
- Export the season as Excel-safe CSV, a page to print and an .ics calendar of the fixtures still to play.
- Backup and restore (one zip), Settings (next match days, look), Help and About.
