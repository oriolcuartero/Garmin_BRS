Param([string]$Device = "approachs50")
$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
& (Join-Path $Root "compile_project.ps1") -ProjectName "Demo" -OutputName "BRSDemoField" -Device $Device
