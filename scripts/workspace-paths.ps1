# 固定工具路径仅为指向本仓库target的目录联接。
function Assert-ArtifactBudget([string]$Root) {
  $python = Get-Command python3,python -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
  if (-not $python) { throw 'Python 3 is required for the 10GB artifact budget check' }
  & $python.Source (Join-Path $Root 'scripts/check-artifact-budget.py') --root $Root | Out-Host
  if ($LASTEXITCODE -ne 0) { throw 'Artifact budget check failed; do not continue generating files' }
}
function Initialize-Workspace([string]$Root, [string]$Project) {
  Assert-ArtifactBudget $Root
  $env:CARGO_TARGET_DIR = Join-Path $Root 'target'
  foreach ($entry in @('build', '.dart_tool')) {
    $destination = Join-Path $Root "target/flutter/$Project/$entry"
    $source = Join-Path $Root "$Project/$entry"
    New-Item -ItemType Directory -Path $destination -Force | Out-Null
    if (Test-Path $source) {
      $item = Get-Item $source -Force
      if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        if ($item.Target -ne $destination) { throw 'Unexpected build junction' }
        continue
      }
      Copy-Item (Join-Path $source '*') $destination -Recurse -Force
      Remove-Item $source -Recurse -Force
    }
    New-Item -ItemType Junction -Path $source -Target $destination | Out-Null
  }
}
function New-WorkspaceRelease([string]$Root, [string]$Product, [string]$Version) {
  if ($Product -notmatch '^[a-zA-Z0-9_+-][a-zA-Z0-9._+-]*$' -or $Version -notmatch '^[a-zA-Z0-9_+-][a-zA-Z0-9._+-]*$' -or $Product.Contains('..') -or $Version.Contains('..')) { throw 'Invalid release path' }
  $stage = Join-Path $Root "target/packages/$Product/$Version"
  Assert-ArtifactBudget $Root
  $output = Join-Path $Root "release/$Product/$Version"
  if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
  New-Item -ItemType Directory -Path $stage -Force | Out-Null
  if (Test-Path (Join-Path $output '.complete')) { Copy-Item (Join-Path $output '*') $stage -Recurse -Force }
  return $stage
}
function Complete-Workspace([string]$Root, [string]$Product, [string]$Version, [string]$Stage) {
  if ($Product -notmatch '^[a-zA-Z0-9_+-][a-zA-Z0-9._+-]*$' -or $Version -notmatch '^[a-zA-Z0-9_+-][a-zA-Z0-9._+-]*$' -or $Product.Contains('..') -or $Version.Contains('..')) { throw 'Invalid release path' }
  $output = Join-Path $Root "release/$Product/$Version"
  $previous = Join-Path $Root "target/previous/$Product/$Version"
  Assert-ArtifactBudget $Root
  New-Item -ItemType Directory -Path (Split-Path $output) -Force | Out-Null
  New-Item -ItemType Directory -Path (Split-Path $previous) -Force | Out-Null
  if (Test-Path $previous) { throw 'Previous release recovery is required' }
  if (Test-Path $output) { Move-Item $output $previous }
  try { Move-Item $Stage $output } catch {
    if (Test-Path $previous) { Move-Item $previous $output }
    throw
  }
  if (Test-Path $previous) { Remove-Item $previous -Recurse -Force }
  New-Item -ItemType File -Path (Join-Path $output '.complete') -Force | Out-Null
  Get-ChildItem (Split-Path $output) -Directory | Where-Object { $_.Name -ne $Version } | Remove-Item -Recurse -Force
  Remove-Item (Join-Path $Root 'target') -Recurse -Force
  Assert-ArtifactBudget $Root
}
