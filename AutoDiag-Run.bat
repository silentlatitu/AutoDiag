@echo off
setlocal EnableExtensions
title AutoDiag

set "ROOT=%~dp0"
if "%ROOT:~-1%"=="\" set "ROOT=%ROOT:~0,-1%"
set "MAIN=%ROOT%\AutoDiag.ps1"

if not exist "%MAIN%" (
    echo [ERROR] AutoDiag.ps1 not found
    pause
    exit /b 1
)
cd /d "%ROOT%"

:MENU
cls
echo.
echo  ============================================================
echo    AutoDiag  -  System diagnostics
echo  ============================================================
echo    1. Full scan        (2-4 min)
echo    2. Light scan       (40-90 s, no disk stress)
echo    3. Manage boot task
echo    4. Open report folder
echo    0. Exit
echo  ============================================================
echo.
set "CH="
set /p "CH=Select [1]: "
if not defined CH set "CH=1"

if "%CH%"=="1" goto FULL
if "%CH%"=="2" goto LIGHT
if "%CH%"=="3" goto TASK
if "%CH%"=="4" goto OPEN
if "%CH%"=="0" goto END
goto FULL

:FULL
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%MAIN%" -Mode full -NoTask
echo.
pause
goto MENU

:LIGHT
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%MAIN%" -Mode light -NoTask
echo.
pause
goto MENU

:TASK
if exist "%ROOT%\AutoDiag-Task.bat" (
    call "%ROOT%\AutoDiag-Task.bat"
) else (
    echo Task manager script not found
    pause
)
goto MENU

:OPEN
set "REPORTDIR=%USERPROFILE%\Documents\AutoDiag"
rem read the configured root from config (fallback to Documents)
for /f "usebackq delims=" %%i in (`powershell -NoProfile -ExecutionPolicy Bypass -Command "$c=Import-PowerShellDataFile 'C:\systemtools_windows\AutoDiag\config\AutoDiag.config.psd1'; $r=$c.Output.Root; if($r){$r=[Environment]::ExpandEnvironmentVariables($r)}; if(-not $r){$r=[Environment]::GetFolderPath('Desktop')}; Write-Output (Join-Path $r $c.Output.DesktopSubFolder)"`) do set "REPORTDIR=%%i"
if exist "%REPORTDIR%" (
    start "" explorer "%REPORTDIR%"
) else (
    echo Report folder not found: %REPORTDIR%
    pause
)
goto MENU

:END
endlocal
exit /b 0
