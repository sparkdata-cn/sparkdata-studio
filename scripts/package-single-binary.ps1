<#
.SYNOPSIS
    一键构建 SparkData Studio 零外置目录单二进制可执行包（Windows PowerShell）。
.DESCRIPTION
    依次执行：
    1. Flutter Web 离线静态资源编译（--no-web-resources-cdn）
    2. Rust Cargo Release 编译（crates/app/build.rs 自动内嵌 apps/flutter/build/web）
    3. 输出单文件产物至 dist/sparkdata-studio-windows-x64/ 并生成 SHA256SUMS.txt
#>
param(
    [switch]$DebugBuild,
    [string]$FlutterBin = "flutter"
)

$ErrorActionPreference = "Stop"
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$FlutterDir = Join-Path $RepoRoot "apps\flutter"

Write-Host "[1/3] Building Flutter Web assets (--no-web-resources-cdn)..." -ForegroundColor Cyan
Push-Location $FlutterDir
try {
    & $FlutterBin build web --release --no-web-resources-cdn
    if ($LASTEXITCODE -ne 0) { throw "Flutter web build failed with exit code $LASTEXITCODE" }
} finally {
    Pop-Location
}

Write-Host "[2/3] Compiling single-binary sparkdata-studio with embedded Web assets..." -ForegroundColor Cyan
Push-Location $RepoRoot
try {
    $env:SPARKDATA_EMBED_WEB = "1"
    $env:RUSTFLAGS = "--remap-path-prefix=$RepoRoot=/sparkdata-studio"
    if ($DebugBuild) {
        cargo build --bin sparkdata-studio
        $BinPath = Join-Path $RepoRoot "target\debug\sparkdata-studio.exe"
    } else {
        cargo build --release --bin sparkdata-studio
        $BinPath = Join-Path $RepoRoot "target\release\sparkdata-studio.exe"
    }
    if ($LASTEXITCODE -ne 0) { throw "Cargo build failed with exit code $LASTEXITCODE" }
} finally {
    Pop-Location
}

Write-Host "[3/3] Staging standalone distribution package..." -ForegroundColor Cyan
$OutDir = Join-Path $RepoRoot "dist\sparkdata-studio-windows-x64"
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
Copy-Item -Force $BinPath (Join-Path $OutDir "sparkdata-studio.exe")
Copy-Item -Force (Join-Path $RepoRoot "LICENSE") (Join-Path $OutDir "LICENSE")
Copy-Item -Force (Join-Path $RepoRoot "README.zh-CN.md") (Join-Path $OutDir "README.zh-CN.md")

$Hash = (Get-FileHash -Algorithm SHA256 (Join-Path $OutDir "sparkdata-studio.exe")).Hash.ToLower()
"$Hash  sparkdata-studio.exe" | Set-Content -Encoding UTF8 (Join-Path $OutDir "SHA256SUMS.txt")

Write-Host "Done! Standalone single binary ready at: $OutDir\sparkdata-studio.exe" -ForegroundColor Green
Write-Host "Double-click sparkdata-studio.exe (or run .\sparkdata-studio.exe) to start http://127.0.0.1:8787" -ForegroundColor Green
