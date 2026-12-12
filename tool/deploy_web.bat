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

rem  * --pwa-strategy=none 关掉 Service Worker 预缓存。
rem    默认策略会把 main.dart.js（4MB+）一起预缓存，安装慢时浏览器直接放弃，
rem    旧 SW 继续用旧缓存供页面，于是「部署了但页面不变」。
rem    用 none 之后生成的入口是 _flutter.loader.load()（不带 SW 配置），
rem    新访客根本不会注册 SW；已经装过旧 SW 的设备会在下次更新检查时
rem    拿到 tool\trim_web.ps1 写入的清理用替身，自动换掉并清空旧缓存。
rem  * tool\trim_web.ps1 还会把入口 URL 改成 main.dart.js?v=<版本号>，
rem    让任何残留缓存都无法命中。

setlocal
cd /d "%~dp0.."

rem Some terminals preset CI=true, which makes wrangler refuse OAuth creds.
set CI=

echo [1/3] flutter build web --release --pwa-strategy=none
call flutter build web --release --no-tree-shake-icons --pwa-strategy=none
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
