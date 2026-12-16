@echo off
setlocal EnableExtensions EnableDelayedExpansion
title AutoDiag Task Manager

set "ROOT=%~dp0"
if "%ROOT:~-1%"=="\" set "ROOT=%ROOT:~0,-1%"
set "CONFIG=%ROOT%\config\AutoDiag.config.psd1"

rem ---- admin check ----
net session >nul 2>&1
if not "%errorlevel%"=="0" (
    echo Requesting administrator privileges...
    powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

:MENU
cls
echo.
echo  ============================================================
echo    AutoDiag  -  Boot task manager
echo  ============================================================
echo    1. Install boot auto-check  (recommended)
echo    2. Uninstall boot auto-check
echo    3. Show task status
echo    4. Run once now (simulate boot)
echo    0. Exit
echo  ============================================================
echo.
set "CH="
set /p "CH=Select [1]: "
if not defined CH set "CH=1"

if "%CH%"=="1" goto INSTALL
if "%CH%"=="2" goto UNINSTALL
if "%CH%"=="3" goto STATUS
if "%CH%"=="4" goto TESTRUN
if "%CH%"=="0" goto END
goto INSTALL

:INSTALL
echo.
echo  Registering task...
powershell -NoProfile -ExecutionPolicy Bypass -Command "Import-PowerShellDataFile -LiteralPath '%CONFIG%' | Out-Null; Set-Location -LiteralPath '%ROOT%'; . '%ROOT%\lib\common.ps1'; . '%ROOT%\lib\task.ps1'; $c = Import-PowerShellDataFile -LiteralPath '%CONFIG%'; Install-ADTask -Cfg $c -Root '%ROOT%'"
echo.
echo  Done. Reports: see Output.Root in config\AutoDiag.config.psd1
echo.
pause
goto MENU

:UNINSTALL
echo.
powershell -NoProfile -ExecutionPolicy Bypass -Command "Set-Location -LiteralPath '%ROOT%'; . '%ROOT%\lib\common.ps1'; . '%ROOT%\lib\task.ps1'; Uninstall-ADTask"
echo.
pause
goto MENU

:STATUS
echo.
schtasks /query /tn "AutoDiag-Startup" /v /fo LIST 2>nul
if errorlevel 1 (
    echo  [NOT INSTALLED] boot task not registered yet
)
echo.
pause
goto MENU

:TESTRUN
echo.
powershell -NoProfile -ExecutionPolicy Bypass -Command "Set-Location -LiteralPath '%ROOT%'; . '%ROOT%\lib\common.ps1'; . '%ROOT%\lib\task.ps1'; $t = Get-ADTaskInfo; if ($t) { Start-ScheduledTask -TaskName 'AutoDiag-Startup'; Write-Host 'Triggered via scheduled task' -ForegroundColor Green } else { Start-Process -FilePath 'wscript.exe' -ArgumentList ('\"%ROOT%\AutoDiag.vbs\" full'); Write-Host 'Task not installed; ran directly' -ForegroundColor Yellow }"
echo.
pause
goto MENU

:END
endlocal
exit /b 0
