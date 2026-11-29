@echo off
rem Rocksmith 2014 Visual Overhaul - song grade table for the crowd DLL (crowd_song_energy.csv). Run again after adding songs.
rem Optional: the game folder; -Rebuild makes every row again (the override file still wins).
set "PSModulePath="
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0song_table.ps1" %*
exit /b %errorlevel%
