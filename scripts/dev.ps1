# SparkData Studio 本地一键构建与启动脚本（Windows PowerShell）
$ErrorActionPreference = "Stop"

$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

$Bind = if ($env:SPARKDATA_BIND) { $env:SPARKDATA_BIND } else { "127.0.0.1:8787" }
$WebDir = if ($env:SPARKDATA_WEB_DIR) { $env:SPARKDATA_WEB_DIR } else { Join-Path $Root "apps\flutter\build\web" }

if (-not (Test-Path (Join-Path $WebDir "index.html"))) {
    $FlutterCmd = Get-Command flutter -ErrorAction SilentlyContinue
    if ($FlutterCmd) {
        Write-Host ">>> 正在构建 Flutter Web 前端..." -ForegroundColor Cyan
        Push-Location (Join-Path $Root "apps\flutter")
        try {
            & flutter pub get
            & flutter build web --release --no-web-resources-cdn
        } finally {
            Pop-Location
        }
    } else {
        Write-Warning "未找到 flutter 命令且尚未生成 $WebDir\index.html，将仅启动后端 API。"
    }
}

Write-Host ">>> 正在构建并启动 SparkData Studio (http://$Bind/)..." -ForegroundColor Green
$env:APP_WEB_ROOT = $WebDir
& cargo run --bin sparkdata-studio -- serve --bind $Bind
