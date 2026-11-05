@echo off
rem logs.bat - grab logs from any Android phone over adb.
rem   logs.bat        save logs right now
rem   logs.bat live   record logs live until you press Ctrl+C (start it before rebooting / reproducing)
rem Uses adb.exe next to this file, in the current folder, or on PATH; logs are saved in that adb folder\logs.
setlocal

set "ADB="
if exist "%~dp0adb.exe" set "ADB=%~dp0adb.exe"
if not defined ADB if exist "%CD%\adb.exe" set "ADB=%CD%\adb.exe"
if not defined ADB for /f "delims=" %%a in ('where adb.exe 2^>nul') do if not defined ADB set "ADB=%%a"
if not defined ADB (
  echo adb.exe not found. Run this from the platform-tools folder, or put it there.
  goto :eof
)
for %%a in ("%ADB%") do set "HERE=%%~dpa"
set "HERE=%HERE:~0,-1%"

for /f %%t in ('powershell -NoProfile -Command "Get-Date -Format yyyyMMdd-HHmmss"') do set "STAMP=%%t"
set "OUT=%HERE%\logs\%STAMP%"
mkdir "%OUT%" 2>nul

echo Waiting for the phone (USB debugging on, allow this PC if asked)...
"%ADB%" wait-for-device

"%ADB%" shell getprop > "%OUT%\props.txt" 2>&1

if /i "%~1"=="live" (
  echo Recording... reproduce the problem, then press Ctrl+C.
  "%ADB%" logcat -b all -v threadtime > "%OUT%\logcat_live.txt" 2>&1
  goto :done
)

echo Saving logs...
"%ADB%" logcat -b all -v threadtime -d > "%OUT%\logcat.txt" 2>&1
"%ADB%" logcat -b crash -v threadtime -d > "%OUT%\crash.txt" 2>&1
"%ADB%" logcat -b events -v threadtime -d > "%OUT%\events.txt" 2>&1
"%ADB%" shell dumpsys dropbox --print > "%OUT%\dropbox.txt" 2>&1
"%ADB%" shell "dmesg 2>/dev/null || su -c dmesg" > "%OUT%\kernel.txt" 2>&1
"%ADB%" shell "ls -la /data/tombstones /data/anr" > "%OUT%\tombstones_list.txt" 2>&1
"%ADB%" pull /data/tombstones "%OUT%\tombstones" > nul 2>&1
"%ADB%" pull /data/anr "%OUT%\anr" > nul 2>&1

:done
echo.
echo Saved to: %OUT%
dir /b "%OUT%"
endlocal
