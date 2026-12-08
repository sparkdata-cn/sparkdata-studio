# Windows本机构建完整Web/桌面发布，成功后保留两版本并清理target。
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
Set-Location $root
. (Join-Path $PSScriptRoot 'workspace-paths.ps1')
Initialize-Workspace $root 'apps/flutter'
$version = ((Select-String -Path Cargo.toml -Pattern '^version = "([^"]+)"').Matches.Groups[1].Value)
$output = Join-Path $root "release/sparkdata-studio/$version"
$stage = New-WorkspaceRelease $root sparkdata-studio $version
$flutter = if ($env:FLUTTER_BIN) { $env:FLUTTER_BIN } else { 'flutter.bat' }
Push-Location apps/flutter
try {
  & $flutter pub get
  if ($LASTEXITCODE -ne 0) { throw 'Flutter dependencies failed' }
  & $flutter build web --release --no-web-resources-cdn
  if ($LASTEXITCODE -ne 0) { throw 'Flutter Web build failed' }
  & $flutter build windows --release
  if ($LASTEXITCODE -ne 0) { throw 'Flutter Windows build failed' }
} finally { Pop-Location }
$env:SPARKDATA_EMBED_WEB = '1'
& cargo build --release --locked -p sparkdata-studio
if ($LASTEXITCODE -ne 0) { throw 'Rust build failed' }
New-Item -ItemType Directory -Path (Join-Path $stage 'bin') -Force | Out-Null
Copy-Item target/release/sparkdata-studio.exe (Join-Path $stage 'bin') -Force
if (Test-Path (Join-Path $stage 'windows')) { Remove-Item (Join-Path $stage 'windows') -Recurse -Force }
Copy-Item target/flutter/apps/flutter/build/windows/x64/runner/Release (Join-Path $stage 'windows') -Recurse -Force
if (Test-Path (Join-Path $stage 'web')) { Remove-Item (Join-Path $stage 'web') -Recurse -Force }
Copy-Item target/flutter/apps/flutter/build/web (Join-Path $stage 'web') -Recurse -Force
Complete-Workspace $root sparkdata-studio $version $stage
Write-Host "发布目录：$output"
