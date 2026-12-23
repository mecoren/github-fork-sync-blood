# 构建桌面应用到 dist/github-fork-sync-blood.exe
param(
    [switch]$Dev,
    [string]$Output = ""
)
$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "blood-env.ps1")
Set-Location $Script:ProjectRoot
if (-not $Output) {
    New-Item -ItemType Directory -Force "dist" | Out-Null
    $Output = Join-Path $Script:ProjectRoot "dist\github-fork-sync-blood.exe"
}
$mode = if ($Dev) { "--dev" } else { "--release" }
Write-Host "==> blood build apps/desktop $mode -o $Output" -ForegroundColor Cyan
blood build apps/desktop $mode -o $Output
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
Write-Host "Built: $Output" -ForegroundColor Green
exit 0
