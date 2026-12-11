@echo off
rem Build and deploy the web app to Cloudflare Pages.
rem   tool\deploy_web.bat          build + deploy
rem   tool\deploy_web.bat build    build only, no deploy
rem
rem Notes:
rem  * --no-tree-shake-icons is required on machines where Windows Smart App
rem    Control blocks Flutter's font-subset.exe (unsigned binary). Without the
rem    flag the build fails at the web_release_bundle step. Side effect: the
rem    full MaterialIcons font (~1.5MB) ships instead of a subset.
rem  * tool\trim_web.ps1 removes ~20MB of engine artifacts we never serve
rem    (skwasm, chromium canvaskit, .symbols). See that script for details.

setlocal
cd /d "%~dp0.."

rem Some terminals preset CI=true, which makes wrangler refuse OAuth creds.
set CI=

echo [1/3] flutter build web --release --no-tree-shake-icons
call flutter build web --release --no-tree-shake-icons
if errorlevel 1 goto fail

echo.
echo [2/3] trim unused engine artifacts
powershell -NoProfile -ExecutionPolicy Bypass -File "tool\trim_web.ps1" -WebRoot "build\web"
if errorlevel 1 goto fail

if /i "%~1"=="build" (
  echo.
  echo build only, skip deploy.
  exit /b 0
)

echo.
echo [3/3] npx wrangler pages deploy build\web --project-name skneo
call npx wrangler pages deploy build\web --project-name skneo
if errorlevel 1 goto fail

echo.
echo done.
exit /b 0

:fail
echo.
echo FAILED. See output above.
exit /b 1
