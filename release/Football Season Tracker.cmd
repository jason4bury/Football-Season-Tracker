@echo off
rem Football Season Tracker - double-click to start it.
rem Each time, this makes (or refreshes) the Football Season Tracker shortcut in this folder and in the Start menu,
rem then starts Football Season Tracker from it. After the first run you can use the shortcut, the Start menu or
rem a pinned taskbar button instead: they start Football Season Tracker without a console window.
rem The execution-policy bypass applies to Football Season Tracker's own run only; no Windows settings are changed.
rem If Football Season Tracker doesn't open, run   "Football Season Tracker.cmd" debug   to start it in this window and see any errors.
setlocal
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if /i "%~1"=="debug" (
    "%PS%" -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0Football-Season-Tracker.ps1"
    pause
    exit /b
)
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0New-FootballSeasonTrackerShortcut.ps1" -Launch
if errorlevel 1 pause
