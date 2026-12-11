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

Write-Host ("trim_web: 删除 {0} 项，释放 {1:N1} MB" -f $removed, ($freed / 1MB)) -ForegroundColor Green
exit 0
