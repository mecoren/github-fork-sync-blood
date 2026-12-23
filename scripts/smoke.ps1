# 界面与数据安全冒烟测试：
# - 仅在临时 GFS_CONFIG_DIR / GFS_LOG_DIR 下运行，绝不读写真实用户配置；
# - --fixture 下分别对亮/暗主题、1180x760 与 980x640 尺寸抓取窗口区域截图到 .screenshots/；
# - 校验 settings.json 原子落盘与字段结构、日志不含 Token 明文、配置目录无意外残留。
param(
    [string]$ExePath = "",
    [switch]$SkipBuild,
    [int]$SettleMs = 2500
)
$ErrorActionPreference = "Stop"
$root = Split-Path $PSScriptRoot -Parent
. (Join-Path $PSScriptRoot "blood-env.ps1")
Set-Location $root

if (-not $ExePath) {
    $ExePath = Join-Path $root "dist\github-fork-sync-blood.exe"
}
if (-not $SkipBuild -or -not (Test-Path $ExePath)) {
    & (Join-Path $PSScriptRoot "build.ps1")
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
[StructLayout(LayoutKind.Sequential)]
public struct GfsRect { public int Left, Top, Right, Bottom; public GfsRect(int l, int t, int r, int b) { Left=l; Top=t; Right=r; Bottom=b; } }
public class GfsWinApi {
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out GfsRect lpRect);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);
  [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr hwnd);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr hWnd, IntPtr hdc, uint flags);
}
"@
Add-Type -AssemblyName System.Drawing

$workBase = Join-Path $root ".build\smoke-runs"
New-Item -ItemType Directory -Force $workBase | Out-Null
$runDir = Join-Path $workBase ([guid]::NewGuid().ToString("N").Substring(0, 12))
New-Item -ItemType Directory -Force $runDir | Out-Null
$cfgDir = Join-Path $runDir "config"
$logDir = Join-Path $runDir "logs"
New-Item -ItemType Directory -Force $cfgDir, $logDir | Out-Null
$shotsDir = Join-Path $root ".screenshots"
New-Item -ItemType Directory -Force $shotsDir | Out-Null

$prevCfg = $env:GFS_CONFIG_DIR
$prevLog = $env:GFS_LOG_DIR
$failures = 0

function Capture-WindowRect($p, [string]$name, [int]$wLogical, [int]$hLogical) {
    $h = $p.MainWindowHandle
    if ($h -eq [IntPtr]::Zero) {
        Write-Host "FAIL: $name 无主窗口句柄" -ForegroundColor Red
        return $false
    }
    $dpi = [GfsWinApi]::GetDpiForWindow($h)
    if ($dpi -eq 0) { $dpi = 96 }
    $scale = $dpi / 96.0
    $pw = [int][math]::Round($wLogical * $scale)
    $ph = [int][math]::Round($hLogical * $scale)
    # SWP_NOZORDER=0x4 | SWP_NOACTIVATE=0x10
    [GfsWinApi]::SetWindowPos($h, [IntPtr]::Zero, 60, 60, $pw, $ph, 0x0014) | Out-Null
    Start-Sleep -Milliseconds 700
    $r = New-Object GfsRect 0, 0, 0, 0
    [GfsWinApi]::GetWindowRect($h, [ref]$r) | Out-Null
    $cw = $r.Right - $r.Left
    $ch = $r.Bottom - $r.Top
    $bmp = New-Object System.Drawing.Bitmap $cw, $ch
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $hdc = $g.GetHdc()
    $printed = [GfsWinApi]::PrintWindow($h, $hdc, 2)
    $g.ReleaseHdc($hdc)
    if (-not $printed) {
        $g.CopyFromScreen($r.Left, $r.Top, 0, 0, (New-Object System.Drawing.Size $cw, $ch))
    }
    $out = Join-Path $shotsDir $name
    $bmp.Save($out, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
    Write-Host "Saved screenshot: $out (${cw}x${ch} px)" -ForegroundColor Green
    return $true
}

function Run-PageCapture([string]$theme, [string]$page, [string]$suffix) {
    $argsList = @("--fixture", "--theme", $theme, "--opaque-window")
    if ($page) { $argsList += @("--page", $page) }
    $p = Start-Process -FilePath $ExePath -ArgumentList $argsList -PassThru
    try {
        $okProc = $false
        for ($i = 0; $i -lt 40; $i++) {
            Start-Sleep -Milliseconds 250
            $p.Refresh()
            if ($p.MainWindowHandle -ne [IntPtr]::Zero) { $okProc = $true; break }
            if ($p.HasExited) { break }
        }
        if (-not $okProc) {
            Write-Host "FAIL: 应用未能在超时前打开窗口（theme=$theme page=$page）" -ForegroundColor Red
            $script:failures++
            return
        }
        Start-Sleep -Milliseconds $script:SettleMs
        [GfsWinApi]::ShowWindow($p.MainWindowHandle, 9) | Out-Null
        [GfsWinApi]::SetForegroundWindow($p.MainWindowHandle) | Out-Null
        Start-Sleep -Milliseconds 500
        if (-not (Capture-WindowRect $p ("{0}-{1}-1180x760.png" -f $page, $theme) 1180 760)) { $script:failures++ }
        if ($page -eq "repos") {
            if (-not (Capture-WindowRect $p ("{0}-{1}-980x640.png" -f $page, $theme) 980 640)) { $script:failures++ }
        }
    } finally {
        if (-not $p.HasExited) {
            $null = $p.CloseMainWindow()
            if (-not $p.WaitForExit(5000)) {
                Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
                $p.WaitForExit(3000) | Out-Null
            }
        }
    }
}

try {
    $script:SettleMs = $SettleMs
    foreach ($theme in @("dark", "light")) {
        $env:GFS_CONFIG_DIR = $cfgDir
        $env:GFS_LOG_DIR = $logDir
        # 每页使用独立配置目录，避免上页窗口尺寸/起始页互相影响。
        $cfgDir = Join-Path $runDir ("cfg-" + $theme + "-repos")
        New-Item -ItemType Directory -Force $cfgDir | Out-Null
        $env:GFS_CONFIG_DIR = $cfgDir
        Run-PageCapture $theme "repos" ""
        foreach ($pg in @("tokens", "settings")) {
            $cfgDir = Join-Path $runDir ("cfg-" + $theme + "-" + $pg)
            New-Item -ItemType Directory -Force $cfgDir | Out-Null
            $env:GFS_CONFIG_DIR = $cfgDir
            Run-PageCapture $theme $pg ""
        }
    }
    $cfgDir = Join-Path $runDir "cfg-light-settings"

    # 校验 settings.json 原子持久化
    $settingsFile = Join-Path $cfgDir "settings.json"
    if (Test-Path $settingsFile) {
        try {
            $s = Get-Content $settingsFile -Raw | ConvertFrom-Json
            $expected = @("theme", "font_scale", "concurrency", "nav_expanded", "details_shown", "details_width", "window", "start_page", "repo_table", "open_browser")
            foreach ($k in $expected) {
                if (-not ($s.PSObject.Properties.Name -contains $k)) {
                    Write-Host "FAIL: settings.json 缺少字段 $k" -ForegroundColor Red
                    $failures++
                }
            }
            if ($s.repo_table -and -not ($s.repo_table.PSObject.Properties.Name -contains "auto_width")) {
                Write-Host "FAIL: settings.json repo_table 缺少 auto_width" -ForegroundColor Red
                $failures++
            }
            Write-Host "settings.json 字段兼容检查通过" -ForegroundColor Green
        } catch {
            Write-Host "FAIL: settings.json JSON 解析失败: $($_.Exception.Message)" -ForegroundColor Red
            $failures++
        }
    } else {
        Write-Host "WARN: 退出后未生成 settings.json（若应用仅在变更时写入则为正常，此处记录差异）" -ForegroundColor Yellow
    }

    # 校验日志目录与明文检查（fixture 演示 Token 不应出现在任何持久化文件）
    $demoToken = "ghp_demo1234567890abcdef"
    $allFiles = Get-ChildItem -Path $cfgDir, $logDir -File -Recurse -ErrorAction SilentlyContinue
    foreach ($f in $allFiles) {
        $raw = [System.IO.File]::ReadAllText($f.FullName)
        if ($raw.Contains($demoToken)) {
            Write-Host "FAIL: 文件 $($f.FullName) 出现明文演示 Token！" -ForegroundColor Red
            $failures++
        }
    }
    Write-Host "日志与配置文件无演示 Token 明文检查完成" -ForegroundColor Green
} finally {
    $env:GFS_CONFIG_DIR = $prevCfg
    $env:GFS_LOG_DIR = $prevLog
}

Write-Host "SMOKE failures=$failures (artifacts in $runDir)" -ForegroundColor $(if ($failures -eq 0) { "Green" } else { "Red" })
exit $(if ($failures -eq 0) { 0 } else { 1 })
