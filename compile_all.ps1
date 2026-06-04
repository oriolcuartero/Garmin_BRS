Param([string]$Device = "approachs50")
$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
& (Join-Path $Root "compile_demo.ps1") -Device $Device
& (Join-Path $Root "compile_pro.ps1") -Device $Device
