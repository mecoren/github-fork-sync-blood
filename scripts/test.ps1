# 运行离线单元测试与 FakeShell 测试（不访问网络）
param(
    [string[]]$Packages = @("packages/gfs-core", "packages/gfs-win", "apps/desktop"),
    [string]$Filter = "",
    [switch]$ShowOutput
)
$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "blood-env.ps1")
Set-Location $Script:ProjectRoot
foreach ($pkg in $Packages) {
    $label = if ($Filter) { "$pkg -k $Filter" } else { $pkg }
    Write-Host "==> blood test $label" -ForegroundColor Cyan
    $argsList = @("test", "--all-errors", $pkg)
    if ($Filter) { $argsList += @("-k", $Filter) }
    if ($ShowOutput) { $argsList += "--show-output" }
    & blood @argsList
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}
exit 0
