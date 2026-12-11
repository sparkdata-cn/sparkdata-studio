<#
.SYNOPSIS
    一键构建 SparkData Studio 零外置目录单二进制桌面可执行包（Windows PowerShell）。
.DESCRIPTION
    依次执行：
    1. Flutter Web 离线静态资源编译（--no-web-resources-cdn）
    2. Rust Cargo Release 编译（默认启用 --features desktop-window 原生独立桌面窗体、零 CMD 黑框，并内嵌 apps/flutter/build/web；若本机无原生 cargo 则支持通过 WSL llvm-mingw/mingw 交叉编译）
    3. 输出产物至 dist/sparkdata-studio-windows-x64/ 并生成 SHA256SUMS.txt
#>
param(
    [switch]$DebugBuild,
    [switch]$NoDesktopWindow,
    [switch]$SkipWebBuild,
    [string]$FlutterBin = $(if ($env:FLUTTER_BIN) { $env:FLUTTER_BIN } else { "flutter" })
)

$ErrorActionPreference = "Stop"
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$FlutterDir = Join-Path $RepoRoot "apps\flutter"

if (-not $SkipWebBuild) {
    Write-Host "[1/3] Building Flutter Web assets (--no-web-resources-cdn)..." -ForegroundColor Cyan
    Push-Location $FlutterDir
    try {
        & $FlutterBin build web --release --no-web-resources-cdn
        if ($LASTEXITCODE -ne 0) { throw "Flutter web build failed with exit code $LASTEXITCODE" }
    } finally {
        Pop-Location
    }
} else {
    Write-Host "[1/3] Skipping Flutter Web build (reusing existing apps/flutter/build/web)..." -ForegroundColor DarkCyan
}

$FeatureArgs = @()
if (-not $NoDesktopWindow) {
    $FeatureArgs = @("--features", "desktop-window")
}

$OutDir = Join-Path $RepoRoot "dist\sparkdata-studio-windows-x64"
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$NeedWebView2Dll = $false
$CrossTargetDir = $null
$ProfileDir = if ($DebugBuild) { "debug" } else { "release" }

Write-Host "[2/3] Compiling single-binary sparkdata-studio.exe with embedded Web assets..." -ForegroundColor Cyan
$NativeCargo = Get-Command cargo -ErrorAction SilentlyContinue
if ($NativeCargo) {
    Push-Location $RepoRoot
    try {
        $CargoHomeWin = if ($env:CARGO_HOME) { $env:CARGO_HOME } else { Join-Path $env:USERPROFILE ".cargo" }
        $RustupHomeWin = if ($env:RUSTUP_HOME) { $env:RUSTUP_HOME } else { Join-Path $env:USERPROFILE ".rustup" }
        $RemapFlags = @(
            "--remap-path-prefix=$RepoRoot=/sparkdata-studio",
            "--remap-path-prefix=$RustupHomeWin=/rustup",
            "--remap-path-prefix=$CargoHomeWin=/cargo"
        )
        $RegSrcWin = Join-Path $CargoHomeWin "registry\src"
        if (Test-Path $RegSrcWin) {
            foreach ($d in Get-ChildItem -Directory $RegSrcWin) {
                $RemapFlags += "--remap-path-prefix=$($d.FullName)=/cargo/src"
            }
        }
        $env:SPARKDATA_EMBED_WEB = "1"
        $env:RUSTFLAGS = ($RemapFlags -join " ")
        if ($DebugBuild) {
            & cargo build @FeatureArgs --bin sparkdata-studio
        } else {
            & cargo build --release @FeatureArgs --bin sparkdata-studio
        }
        if ($LASTEXITCODE -ne 0) { throw "Cargo build failed with exit code $LASTEXITCODE" }
        $BinPath = Join-Path $RepoRoot "target\$ProfileDir\sparkdata-studio.exe"
    } finally {
        Pop-Location
    }
} else {
    Write-Host "      Native Windows cargo not in PATH; cross-compiling via WSL..." -ForegroundColor Yellow
    $Drive = $RepoRoot.Substring(0, 1).ToLower()
    $WslRepo = "/mnt/$Drive" + ($RepoRoot.Substring(2) -replace '\\', '/')
    $ProfileFlag = if ($DebugBuild) { "" } else { "--release" }
    $FeatureStr = if ($NoDesktopWindow) { "" } else { "--features desktop-window" }
    $ExtraBin = if ($env:SPARKDATA_WSL_MINGW_BIN) { "$($env:SPARKDATA_WSL_MINGW_BIN):" } else { "" }
    $BashCmd = @"
set -e
export PATH="${ExtraBin}`$HOME/.cargo/bin:`$PATH"
export SPARKDATA_EMBED_WEB=1
CARGO_DIR="`${CARGO_HOME:-`$HOME/.cargo}"
RUSTUP_DIR="`${RUSTUP_HOME:-`$HOME/.rustup}"
REMAP_FLAGS="--remap-path-prefix=$WslRepo=/sparkdata-studio --remap-path-prefix=`$RUSTUP_DIR=/rustup --remap-path-prefix=`$CARGO_DIR=/cargo"
if [ -d "`$CARGO_DIR/registry/src" ]; then
  for reg_sub in "`$CARGO_DIR/registry/src"/*; do
    if [ -d "`$reg_sub" ]; then
      REMAP_FLAGS="`$REMAP_FLAGS --remap-path-prefix=`$reg_sub=/cargo/src"
    fi
  done
fi
export RUSTFLAGS="`$REMAP_FLAGS"
export CARGO_TARGET_X86_64_PC_WINDOWS_GNU_LINKER=x86_64-w64-mingw32-gcc
export CC_x86_64_pc_windows_gnu=x86_64-w64-mingw32-gcc
export CXX_x86_64_pc_windows_gnu=x86_64-w64-mingw32-g++
export AR_x86_64_pc_windows_gnu=x86_64-w64-mingw32-ar
cd '$WslRepo'
cargo build $ProfileFlag --target x86_64-pc-windows-gnu $FeatureStr --bin sparkdata-studio
"@
    $CleanScript = ($BashCmd -replace "`r`n", "`n")
    $B64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($CleanScript))
    & wsl -e bash -lc "echo $B64 | base64 -d | bash"
    if ($LASTEXITCODE -ne 0) { throw "WSL Windows cross-compilation failed with exit code $LASTEXITCODE" }
    $BinPath = Join-Path $RepoRoot "target\x86_64-pc-windows-gnu\$ProfileDir\sparkdata-studio.exe"
    $CrossTargetDir = Join-Path $RepoRoot "target\x86_64-pc-windows-gnu\$ProfileDir"
    $NeedWebView2Dll = (-not $NoDesktopWindow)
}

Write-Host "[3/3] Staging standalone distribution package..." -ForegroundColor Cyan
$TargetExe = Join-Path $OutDir "sparkdata-studio.exe"
$OldBakExe = Join-Path $OutDir "sparkdata-studio.old.bak"
if (Test-Path $OldBakExe) {
    Remove-Item -Force $OldBakExe -ErrorAction SilentlyContinue
}
try {
    Copy-Item -Force $BinPath $TargetExe
} catch {
    # 若旧版 sparkdata-studio.exe 正处于运行状态导致覆盖锁死，利用 NTFS 原地重命名旧进程镜像后写入新版可执行文件
    Move-Item -Force $TargetExe $OldBakExe
    Copy-Item -Force $BinPath $TargetExe
}
if ($NeedWebView2Dll -and $CrossTargetDir) {
    $LoaderDll = Get-ChildItem -Path (Join-Path $CrossTargetDir "build") -Recurse -Filter "WebView2Loader.dll" -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -match '[\\/]x64[\\/]WebView2Loader\.dll$' } |
        Select-Object -First 1
    if ($LoaderDll) {
        $TargetDll = Join-Path $OutDir "WebView2Loader.dll"
        try {
            Copy-Item -Force $LoaderDll.FullName $TargetDll
        } catch {
            # 若 WebView2Loader.dll 已被当前运行中的实例加载且文件已就位，静默复用现有二进制
            if (-not (Test-Path $TargetDll)) { throw }
        }
    }
}
if (Test-Path (Join-Path $RepoRoot "resources")) {
    $DestRes = Join-Path $OutDir "resources"
    if (Test-Path $DestRes) {
        Remove-Item -Recurse -Force $DestRes
    }
    Copy-Item -Recurse -Force (Join-Path $RepoRoot "resources") $DestRes
}
if (Test-Path (Join-Path $RepoRoot ".env.example")) {
    Copy-Item -Force (Join-Path $RepoRoot ".env.example") (Join-Path $OutDir ".env.example")
}
Copy-Item -Force (Join-Path $RepoRoot "LICENSE") (Join-Path $OutDir "LICENSE")
Copy-Item -Force (Join-Path $RepoRoot "README.md") (Join-Path $OutDir "README.md")
Copy-Item -Force (Join-Path $RepoRoot "README.zh-CN.md") (Join-Path $OutDir "README.zh-CN.md")

$Sums = @()
$ExeHash = (Get-FileHash -Algorithm SHA256 (Join-Path $OutDir "sparkdata-studio.exe")).Hash.ToLower()
$Sums += "$ExeHash  sparkdata-studio.exe"
if (Test-Path (Join-Path $OutDir "WebView2Loader.dll")) {
    $DllHash = (Get-FileHash -Algorithm SHA256 (Join-Path $OutDir "WebView2Loader.dll")).Hash.ToLower()
    $Sums += "$DllHash  WebView2Loader.dll"
}
$Sums | Set-Content -Encoding UTF8 (Join-Path $OutDir "SHA256SUMS.txt")

# 强制校验打包后的二进制 --version 与 Cargo.toml 版本严格一致，防止旧产物残留误用
$CargoTomlText = Get-Content -Raw -Encoding UTF8 (Join-Path $RepoRoot "Cargo.toml")
if ($CargoTomlText -match '(?m)^version\s*=\s*"([^"]+)"') {
    $ExpectedVer = "sparkdata-studio $($Matches[1])"
    $ActualVer = (& $TargetExe --version 2>&1 | Out-String).Trim()
    if ($ActualVer -ne $ExpectedVer) {
        throw "Packaged binary version mismatch! Expected '$ExpectedVer', got '$ActualVer'"
    }
    Write-Host "Verified binary version: $ActualVer" -ForegroundColor Cyan
}

# 字节级扫描打包二进制：强制阻断任何本机个人用户路径（/home/<user>、C:\Users\<user>、/mnt/<drive>）或本地镜像源指纹残留
$BinTextLatin1 = [System.Text.Encoding]::GetEncoding("ISO-8859-1").GetString([System.IO.File]::ReadAllBytes($TargetExe))
$LeakPatterns = @(
    '/home/[A-Za-z0-9._-]+/',
    'C:\\Users\\[A-Za-z0-9._-]+',
    '/mnt/[a-z]/[A-Za-z0-9._-]+',
    'rsproxy\.cn'
)
foreach ($pat in $LeakPatterns) {
    $m = [regex]::Match($BinTextLatin1, $pat, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if ($m.Success) {
        throw "SECURITY BLOCK: Packaged binary leaked local developer path/mirror pattern '$pat' (matched: '$($m.Value)')"
    }
}
Write-Host "Verified binary path sanitization: 0 local developer path leaks" -ForegroundColor Cyan

Write-Host "Done! Standalone desktop package ready at: $OutDir\sparkdata-studio.exe" -ForegroundColor Green
Write-Host "Double-click sparkdata-studio.exe to launch native desktop window (or pass --browser for system browser mode)." -ForegroundColor Green
