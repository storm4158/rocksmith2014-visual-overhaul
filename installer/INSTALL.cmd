@echo off
rem Rocksmith 2014 Visual Overhaul - install (Windows PowerShell 5.1). Optional argument: the game folder.
rem A PowerShell 7 module path inherited from a terminal breaks Windows PowerShell 5.1 modules: reset it.
set "PSModulePath="
if "%~1"=="" goto auto
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup\rsmod.ps1" -Action Install -GameDir "%~1"
exit /b %errorlevel%
:auto
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup\rsmod.ps1" -Action Install
exit /b %errorlevel%
