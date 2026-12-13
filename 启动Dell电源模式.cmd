@echo off
setlocal
set "SCRIPT=%~dp0DellOptimizerPowerMode.ps1"
if not exist "%SCRIPT%" (
    echo [ERROR] DellOptimizerPowerMode.ps1 not found next to this launcher.
    pause
    exit /b 1
)
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%SCRIPT%" -Gui
exit /b 0
