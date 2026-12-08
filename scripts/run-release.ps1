# 运行已完成的Windows发布；仅终止本启动器创建的伴随服务。
param([switch]$Web)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$release = Get-ChildItem (Join-Path $root 'release/sparkdata-studio') -Directory | Where-Object { (Test-Path (Join-Path $_.FullName '.complete')) -and (Test-Path (Join-Path $_.FullName 'bin/sparkdata-studio.exe')) } | Sort-Object { (Get-Item (Join-Path $_.FullName '.complete')).LastWriteTimeUtc } -Descending | Select-Object -First 1
if (-not $release) { throw '请先运行scripts/build-windows.ps1' }
$env:APP_WEB_ROOT = Join-Path $release.FullName 'web'
Set-Location $root
$server = $null
try {
  try { $ready = Invoke-RestMethod -Uri 'http://127.0.0.1:8787/api/v1/status' -TimeoutSec 2 } catch { $ready = $null }
  if (-not $ready) {
    $server = Start-Process (Join-Path $release.FullName 'bin/sparkdata-studio.exe') -ArgumentList @('serve', '--bind', '127.0.0.1:8787') -PassThru -NoNewWindow
    for ($attempt = 0; $attempt -lt 60; $attempt++) {
      try { $ready = Invoke-RestMethod -Uri 'http://127.0.0.1:8787/api/v1/status' -TimeoutSec 2; break } catch { Start-Sleep -Milliseconds 250 }
    }
  }
  if ($ready.mode -ne 'local_research') { throw '本机端口不是SparkData服务' }
  if ($Web) { Start-Process 'http://127.0.0.1:8787/' } else { Start-Process (Join-Path $release.FullName 'windows/sparkdata_studio.exe') }
  if ($server) { Wait-Process -Id $server.Id }
} finally { if ($server -and -not $server.HasExited) { Stop-Process -Id $server.Id } }
