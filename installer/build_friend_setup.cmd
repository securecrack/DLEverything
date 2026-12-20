@echo off
rem Builds the friend setup file: dist\DLEverything-Setup.zip
rem Prompts for the free Mozilla (AMO) API key + secret, signs the add-on once,
rem and packs everything into one single-click installer.
setlocal
set "WEB_EXT_API_KEY="
set "WEB_EXT_API_SECRET="
echo.
echo   DLEverything - build one-click friend setup
echo   -------------------------------------------
echo.
echo   You need free Mozilla API credentials (one time):
echo     https://addons.mozilla.org/developers/addon/api/key/
echo     (enable two-factor authentication on your Mozilla account first)
echo.
set /p "WEB_EXT_API_KEY=  API key (JWT issuer): "
set /p "WEB_EXT_API_SECRET=  API secret: "
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0make_payload.ps1"
set "RC=%ERRORLEVEL%"
echo.
if not "%RC%"=="0" (
  echo   Build did not finish - read the message above.
) else (
  echo   Done. Send the file in the dist folder to your friend.
)
pause
