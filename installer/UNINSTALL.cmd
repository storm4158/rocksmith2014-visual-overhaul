@echo off
rem Rocksmith 2014 Visual Overhaul - uninstall (Windows PowerShell 5.1). Optional argument: the game folder.
rem A PowerShell 7 module path inherited from a terminal breaks Windows PowerShell 5.1 modules: reset it.
set "PSModulePath="
if "%~1"=="" goto auto
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup\rsmod.ps1" -Action Uninstall -GameDir "%~1"
exit /b %errorlevel%
:auto
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup\rsmod.ps1" -Action Uninstall
exit /b %errorlevel%
