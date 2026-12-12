# Post-build slimming + entry patching for the Flutter web bundle.
#
# NOTE: keep this file pure ASCII. Windows PowerShell 5.1 reads .ps1 files as
# ANSI (GBK on zh-CN), so non-ASCII comments corrupt the parser.
#
# `flutter build web` emits engine artifacts this project never serves:
#   canvaskit/skwasm*.{js,wasm}    wasm renderer, ~13MB
#   *.symbols                      source maps, ~5.5MB
# Dropping them keeps each deploy ~14MB smaller.
#
# DO NOT delete canvaskit/chromium/. Chromium-based browsers (Chrome / Edge /
# every domestic shell browser) request canvaskit/chromium/canvaskit.js first.
# If that path is missing, the SPA fallback answers with index.html and a 200,
# the browser refuses to execute it because of nosniff, and the engine falls
# back to www.gstatic.com - which is unreachable from mainland China, leaving
# the app stuck on a blank screen.

param([string]$WebRoot = "build\web")

$ErrorActionPreference = "Stop"

if (-not (Test-Path $WebRoot)) {
  Write-Host "trim_web: $WebRoot not found, skipping" -ForegroundColor Yellow
  exit 1
}

$removed = 0
$freed = 0

function Remove-Target([string]$Path) {
  if (Test-Path $Path) {
    $size = 0
    if ((Get-Item $Path).PSIsContainer) {
      $size = (Get-ChildItem $Path -Recurse -File | Measure-Object Length -Sum).Sum
    } else {
      $size = (Get-Item $Path).Length
    }
    Remove-Item $Path -Recurse -Force
    $script:removed += 1
    $script:freed += $size
  }
}

# Only CanvasKit is used: drop the wasm renderer variants.
Remove-Target (Join-Path $WebRoot "canvaskit\skwasm.wasm")
Remove-Target (Join-Path $WebRoot "canvaskit\skwasm.js")
Remove-Target (Join-Path $WebRoot "canvaskit\skwasm_heavy.wasm")
Remove-Target (Join-Path $WebRoot "canvaskit\skwasm_heavy.js")

# Debug symbols and source maps.
Get-ChildItem $WebRoot -Recurse -File -Include *.symbols, *.map -ErrorAction SilentlyContinue |
  ForEach-Object { Remove-Target $_.FullName }

# Replace the generated Service Worker with a no-op net.
#
# Flutter's offline-first worker precaches main.dart.js. Installing it takes
# 4MB+, and browsers give up after a few seconds, so the *old* worker keeps
# serving the *old* cache: the code is deployed but the page never changes.
# This stub has no fetch listener (every request goes to the network) and only
# wipes leftover caches. It deliberately skips clients.claim(): stealing a page
# mid-load would force a re-fetch of everything.
$stub = @'
// skneo: lightweight Service Worker. It intercepts no requests.
// Its only job is to drop caches left behind by older versions.
self.addEventListener("install", () => self.skipWaiting());

self.addEventListener("activate", (event) => {
  event.waitUntil(
    (async () => {
      try {
        const keys = await caches.keys();
        await Promise.all(keys.map((key) => caches.delete(key)));
      } catch (_) {
        // cache cleanup is best-effort
      }
    })()
  );
});
'@
[System.IO.File]::WriteAllText(
  (Join-Path $WebRoot "flutter_service_worker.js"),
  $stub,
  (New-Object System.Text.UTF8Encoding($false))
)

Write-Host ("trim_web: removed {0} item(s), freed {1:N1} MB" -f $removed, ($freed / 1MB)) -ForegroundColor Green

# Patch flutter_bootstrap.js:
#   1. main.dart.js -> main.dart.js?v=<appVersion>
#      Without a changing URL, any surviving cache layer can keep serving the
#      previous bundle, which looks like "deployed but nothing changed".
#   2. canvasKitBaseUrl -> /canvaskit/
#      Flutter points CanvasKit at Google's CDN by default. gstatic is blocked
#      in mainland China, and without CanvasKit the app cannot boot at all -
#      the symptom is a long blank screen. The bundle already ships canvaskit/.
$bootstrapPath = Join-Path $WebRoot "flutter_bootstrap.js"
$versionFile = Join-Path $PSScriptRoot "..\lib\app_version.dart"
if ((Test-Path $bootstrapPath) -and (Test-Path $versionFile)) {
  $versionMatch = [regex]::Match(
    [System.IO.File]::ReadAllText((Resolve-Path $versionFile)),
    "appVersion\s*=\s*'([^']+)'"
  )
  if ($versionMatch.Success) {
    $appVersion = $versionMatch.Groups[1].Value
    $bootstrap = [System.IO.File]::ReadAllText((Resolve-Path $bootstrapPath))

    $patched = [regex]::Replace(
      $bootstrap,
      'main\.dart\.js(?!\?)',
      "main.dart.js?v=$appVersion"
    )

    $patched = [regex]::Replace(
      $patched,
      '_flutter\.loader\.load\(\s*\)',
      '_flutter.loader.load({config:{canvasKitBaseUrl:"/canvaskit/"}})'
    )

    [System.IO.File]::WriteAllText(
      (Resolve-Path $bootstrapPath),
      $patched,
      (New-Object System.Text.UTF8Encoding($false))
    )
    Write-Host ("trim_web: entry tagged v{0}, CanvasKit served locally" -f $appVersion) -ForegroundColor Green
  }
}

exit 0
