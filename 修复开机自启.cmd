@echo off
setlocal
rem Repair the "Dell Power Mode Tray" logon task after the folder was moved.
rem This launcher self-elevates through Fix-Autostart.ps1 (UAC prompt).
set "FIXER=%~dp0tools\Fix-Autostart.ps1"
if not exist "%FIXER%" (
    echo [ERROR] tools\Fix-Autostart.ps1 not found next to this launcher.
    pause
    exit /b 1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%FIXER%"
echo.
pause
