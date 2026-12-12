# 构建后瘦身：删掉本次发布用不到的引擎产物。
#
# flutter build web 默认会把 CanvasKit、skwasm（wasm 渲染器）、chromium 变体
# 以及调试用的 .symbols 全打进 build/web，本项目只跑 CanvasKit，其余纯属冗余：
#   canvaskit/chromium/canvaskit.wasm   5.4MB
#   canvaskit/skwasm_heavy.wasm         4.8MB
#   canvaskit/skwasm.wasm               3.4MB
#   *.symbols                           ~5.5MB
# 这些文件不但让每次部署多传 20MB，还会进 flutter_service_worker.js 的
# 资源清单，拖慢 Service Worker 安装（浏览器报
# "prepareServiceWorker took more than 4000ms" 就是它）。
#
# 注意：将来如果改用 `flutter build web --wasm`，请删掉 skwasm 相关删除行。

param([string]$WebRoot = "build\web")

$ErrorActionPreference = "Stop"

if (-not (Test-Path $WebRoot)) {
  Write-Host "trim_web: $WebRoot 不存在，跳过" -ForegroundColor Yellow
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

# 只用 CanvasKit：删掉 wasm 渲染器与 chromium 变体
Remove-Target (Join-Path $WebRoot "canvaskit\chromium")
Remove-Target (Join-Path $WebRoot "canvaskit\skwasm.wasm")
Remove-Target (Join-Path $WebRoot "canvaskit\skwasm.js")
Remove-Target (Join-Path $WebRoot "canvaskit\skwasm_heavy.wasm")
Remove-Target (Join-Path $WebRoot "canvaskit\skwasm_heavy.js")

# 调试符号与 source map
Get-ChildItem $WebRoot -Recurse -File -Include *.symbols, *.map -ErrorAction SilentlyContinue |
  ForEach-Object { Remove-Target $_.FullName }

# 用一个「不拦截请求」的替身换掉 Flutter 生成的 Service Worker。
#
# 原来的 flutter_service_worker.js 会把 main.dart.js 一起预缓存，安装慢（4MB+）
# 时浏览器直接放弃，旧 SW 继续用旧缓存工作——表现就是「代码已上线，页面还是
# 上一版」，连开发者自己都刷不出来。
#
# 这里换成一段没有 fetch 监听的脚本：它不拦截任何请求（资源全部走网络，
# 配合入口文件的 no-cache 做到发版即生效），同时把历史遗留的缓存清干净。
# 注意不能直接删文件：SPA 兜底会用 index.html 以 200 返回它，
# 浏览器拿到 HTML 会判定更新失败，旧 SW 反而永远赖着。
$stub = @'
// skneo: lightweight Service Worker. It intercepts no requests.
// Its only job is to drop caches left behind by older versions.
// Deliberately does NOT call clients.claim(): taking over a page mid-load
// would force it to re-fetch everything. The next navigation picks this up.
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

Write-Host ("trim_web: 删除 {0} 项，释放 {1:N1} MB" -f $removed, ($freed / 1MB)) -ForegroundColor Green

# 给入口脚本加上版本号，彻底绕过缓存。
#
# flutter_bootstrap.js 里写死了要加载 "main.dart.js"。只要这个 URL 不变，
# 浏览器里任何一层旧缓存（HTTP 缓存、内存缓存、残留的 Service Worker）
# 都可能继续拿上一版代码，表现为「部署成功了但页面没变」。
# 这里把入口 URL 改成 main.dart.js?v=<appVersion>，每次发版 URL 都不同，
# 旧缓存自然失效；同时文件本身仍保留原名，不会被 SPA 兜底干扰。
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
    [System.IO.File]::WriteAllText(
      (Resolve-Path $bootstrapPath),
      $patched,
      (New-Object System.Text.UTF8Encoding($false))
    )
    Write-Host ("trim_web: 入口脚本已加版本标记 v{0}" -f $appVersion) -ForegroundColor Green
  }
}

exit 0
