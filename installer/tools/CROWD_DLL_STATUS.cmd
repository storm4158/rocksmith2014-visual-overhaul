@echo off
set "PSModulePath="
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0crowd_dll.ps1" -Action Status
