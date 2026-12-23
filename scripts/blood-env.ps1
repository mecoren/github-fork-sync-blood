# 导入 Blood 工具链与 VS2022 环境（供其他脚本点源调用）
$ErrorActionPreference = "Stop"
. C:\Develop\env\blood\env.ps1
$Script:ProjectRoot = Split-Path $PSScriptRoot -Parent
