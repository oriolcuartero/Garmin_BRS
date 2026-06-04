Param(
    [Parameter(Mandatory=$true)]
    [string]$ProjectName,

    [Parameter(Mandatory=$true)]
    [string]$OutputName,

    [string]$Device = "approachs50"
)

$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$ProjectPath = Join-Path $Root $ProjectName
$Key = Join-Path $Root "developer_key.der"

$MonkeyC = (Get-ChildItem "$env:APPDATA\Garmin\ConnectIQ" -Recurse -Filter "monkeyc.bat" -ErrorAction SilentlyContinue | Select-Object -First 1).FullName
if ($null -eq $MonkeyC -or $MonkeyC -eq "") {
    $MonkeyC = (Get-ChildItem "$env:APPDATA\Garmin\ConnectIQ" -Recurse -Filter "monkeyc.exe" -ErrorAction SilentlyContinue | Select-Object -First 1).FullName
}

Write-Host "Proyecto:" $ProjectPath
Write-Host "Dispositivo:" $Device
Write-Host "MonkeyC:" $MonkeyC
Write-Host "Developer Key:" $Key

if (!(Test-Path $ProjectPath)) {
    throw "No existe la carpeta del proyecto: $ProjectPath"
}

if ($null -eq $MonkeyC -or $MonkeyC -eq "" -or !(Test-Path $MonkeyC)) {
    throw "No se ha encontrado monkeyc. Abre Garmin SDK Manager y asegúrate de tener instalado el SDK."
}

if (!(Test-Path $Key)) {
    throw "No existe developer_key.der en la raíz. En VS Code: Ctrl+Shift+P -> Monkey C: Generate a Developer Key. Guárdala como $Key"
}

New-Item -ItemType Directory -Force (Join-Path $ProjectPath "bin") | Out-Null
Set-Location $ProjectPath

& $MonkeyC -f "monkey.jungle" -o "bin\$OutputName.prg" -y $Key -d $Device

if ($LASTEXITCODE -eq 0) {
    Write-Host "Compilación correcta:" (Join-Path $ProjectPath "bin\$OutputName.prg") -ForegroundColor Green
} else {
    throw "La compilación falló. Revisa el error anterior."
}
