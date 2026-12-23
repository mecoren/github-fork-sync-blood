# 构建并用参数启动应用（例如：.\scripts\run.ps1 -AppArgs @("--fixture","--theme","dark")）
param(
    [string[]]$AppArgs = @("--fixture"),
    [switch]$Dev,
    [switch]$SkipBuild
)
$ErrorActionPreference = "Stop"
$root = Split-Path $PSScriptRoot -Parent
$exe = Join-Path $root "dist\github-fork-sync-blood.exe"
if (-not $SkipBuild -or -not (Test-Path $exe)) {
    $buildArgs = @{}
    if ($Dev) { $buildArgs.Dev = $true }
    & (Join-Path $PSScriptRoot "build.ps1") @buildArgs
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}
Write-Host "==> $exe $($AppArgs -join ' ')" -ForegroundColor Cyan
& $exe @AppArgs
exit $LASTEXITCODE
