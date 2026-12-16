@echo off
setlocal EnableExtensions
title AutoDiag Dashboard

set "ROOT=%~dp0"
if "%ROOT:~-1%"=="\" set "ROOT=%ROOT:~0,-1%"
set "SRV=%ROOT%\src\dashboard_server.ps1"
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"

if not exist "%SRV%" (
    echo [ERROR] dashboard_server.ps1 not found
    pause
    exit /b 1
)

:MENU
cls
echo.
echo  ============================================================
echo    AutoDiag  Dashboard
echo  ============================================================
echo    1. Start now        (port 8787, opens browser)
echo    2. Start silent     (background, waits, then opens)
echo    3. Start on LAN     (0.0.0.0, needs admin)
echo    4. Stop running     (kill server on port 8787)
echo    5. Open dashboard
echo    0. Exit
echo  ============================================================
echo.
set "CH="
set /p "CH=Select [1]: "
if not defined CH set "CH=2"

if "%CH%"=="1" goto START
if "%CH%"=="2" goto SILENT
if "%CH%"=="3" goto LAN
if "%CH%"=="4" goto STOP
if "%CH%"=="5" goto OPEN
if "%CH%"=="0" goto END
goto SILENT

:START
echo.
rem check if already running
echo  Checking server status...
powershell -NoProfile -ExecutionPolicy Bypass -Command "try { $r = Invoke-WebRequest 'http://127.0.0.1:8787/api/ping' -UseBasicParsing -TimeoutSec 2 -ErrorAction Stop; if ($r.StatusCode -eq 200) { exit 0 } else { exit 1 } } catch { exit 1 }" >nul 2>&1
if "%errorlevel%"=="0" (
    echo  Server is already running. Opening browser...
    start "" "http://127.0.0.1:8787/cc.html"
    timeout /t 2 >nul
    goto MENU
)
echo  Starting on http://127.0.0.1:8787/cc.html
echo  Close this window to stop the server.
echo.
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%SRV%" -Port 8787
set "RC=%errorlevel%"
if "%RC%"=="2" (
    echo.
    echo  Server was already running. Browser opened.
    timeout /t 2 >nul
    goto MENU
)
if "%RC%"=="1" (
    echo.
    echo  Port conflict. Try starting on another port:
    set "ALT="
    set /p "ALT=Enter port [8788]: "
    if not defined ALT set "ALT=8788"
    "%PS%" -NoProfile -ExecutionPolicy Bypass -File "%SRV%" -Port %ALT%
)
echo.
pause
goto MENU

:SILENT
echo.
echo  Starting in background...
start "" wscript //nologo "%ROOT%\AutoDiag-Dashboard.vbs" 8787 127.0.0.1
echo  Waiting for server, browser will open automatically.
timeout /t 6 >nul
goto MENU

:LAN
echo.
net session >nul 2>&1
if not "%errorlevel%"=="0" (
    echo  Need admin for 0.0.0.0 binding. Relaunching...
    powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%SRV%" -Port 8787 -Bind 0.0.0.0
echo.
pause
goto MENU

:STOP
echo.
set "FOUND="
for /f "tokens=5" %%p in ('netstat -ano ^| findstr ":8787" ^| findstr "LISTENING"') do (
    echo  Killing PID %%p
    taskkill /PID %%p /F >nul 2>&1
    set "FOUND=1"
)
if not defined FOUND echo  Nothing listening on 8787.
timeout /t 2 >nul
goto MENU

:OPEN
start "" "http://127.0.0.1:8787/cc.html"
goto MENU

:END
endlocal
exit /b 0
