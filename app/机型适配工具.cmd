@echo off
setlocal
if not "%~1"=="" goto commandline
start "" powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0YMCC-Launcher.ps1" -DesktopLaunch -Adapter
exit /b %errorlevel%
:commandline
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0YMCC-Launcher.ps1" -Adapter %*
exit /b %errorlevel%
