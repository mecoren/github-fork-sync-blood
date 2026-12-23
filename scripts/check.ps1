# 类型与能力静态检查（纯离线）
param([string[]]$Packages = @("packages/gfs-core", "packages/gfs-win", "apps/desktop"))
$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "blood-env.ps1")
Set-Location $Script:ProjectRoot
foreach ($pkg in $Packages) {
    Write-Host "==> blood check $pkg" -ForegroundColor Cyan
    blood check --all-errors $pkg
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}
exit 0
