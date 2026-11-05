@echo off
rem collect_device.bat - collect what the ColorOS port build needs from a Pixel (no root needed).
rem Run it with the phone booted into its NORMAL ROM (not the GSI), USB debugging on.
rem Uses adb.exe next to this file, in the current folder, or on PATH - and saves the result
rem (device_<codename>.zip) in that same adb / platform-tools folder. Send that zip to whoever builds the image.
setlocal

set "ADB="
if exist "%~dp0adb.exe" set "ADB=%~dp0adb.exe"
if not defined ADB if exist "%CD%\adb.exe" set "ADB=%CD%\adb.exe"
if not defined ADB for /f "delims=" %%a in ('where adb.exe 2^>nul') do if not defined ADB set "ADB=%%a"
if not defined ADB (
  echo adb.exe not found. Run this from the platform-tools folder, or put it there.
  goto :end
)
for %%a in ("%ADB%") do set "HERE=%%~dpa"
set "HERE=%HERE:~0,-1%"

echo Waiting for the phone (USB debugging on, allow this PC if asked)...
"%ADB%" wait-for-device

set "DEV="
for /f "usebackq delims=" %%d in (`""%ADB%" shell getprop ro.product.vendor.device"`) do set "DEV=%%d"
if "%DEV%"=="" set "DEV=unknown"
echo Phone: %DEV%

set "OUT=%HERE%\device_%DEV%"
if exist "%OUT%" rmdir /s /q "%OUT%"
mkdir "%OUT%"

echo Collecting...
"%ADB%" shell getprop > "%OUT%\props.txt" 2>&1
"%ADB%" pull /vendor/etc/selinux "%OUT%\vendor_selinux" > nul 2>&1
"%ADB%" pull /odm/etc/selinux "%OUT%\odm_selinux" > nul 2>&1
"%ADB%" pull /vendor/etc/vintf "%OUT%\vendor_vintf" > nul 2>&1
"%ADB%" pull /vendor/overlay "%OUT%\vendor_overlay" > nul 2>&1
"%ADB%" shell dumpsys display > "%OUT%\display.txt" 2>&1
"%ADB%" shell dumpsys window displays > "%OUT%\window_displays.txt" 2>&1
"%ADB%" shell "wm size; wm density" > "%OUT%\wm.txt" 2>&1
"%ADB%" shell cmd overlay list > "%OUT%\overlays.txt" 2>&1
"%ADB%" shell dumpsys sensorservice > "%OUT%\sensors.txt" 2>&1

if not exist "%OUT%\vendor_selinux" (
  echo.
  echo ERROR: could not copy /vendor/etc/selinux from the phone. Is it booted into its normal ROM?
  goto :end
)

if exist "%HERE%\device_%DEV%.zip" del "%HERE%\device_%DEV%.zip"
tar -a -c -f "%HERE%\device_%DEV%.zip" -C "%HERE%" "device_%DEV%"
if not exist "%HERE%\device_%DEV%.zip" (
  echo.
  echo ERROR: could not create the zip. The collected files are in %OUT%
  goto :end
)
echo.
echo Done: %HERE%\device_%DEV%.zip
echo Send that zip file.

:end
endlocal
