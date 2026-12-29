# Builds Count Dictula into build\app, or another folder of build, ready to run.
# Run fetch-deps.ps1 and build-speech.ps1 first.
param([string]$Folder = 'app')
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$out = Join-Path $root "build\$Folder"
New-Item -ItemType Directory -Force (Join-Path $out 'models') | Out-Null
Push-Location $root
try {
    $ErrorActionPreference = 'Continue'
    & blood build dictula.main -o (Join-Path $out 'count-dictula.exe')
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    $ErrorActionPreference = 'Stop'
} finally { Pop-Location }
foreach ($name in 'en-ru-uk.tzf', 'silero_vad.onnx', 'tinylid.bin') {
    $target = Join-Path $out "models\$name"
    if (-not (Test-Path $target)) { Copy-Item (Join-Path $root "build\models\$name") $target }
}
foreach ($name in 'tray-listening.ico', 'tray-busy.ico') { Copy-Item -Force (Join-Path $root "app\$name") $out }
Get-Item (Join-Path $out 'count-dictula.exe') | ForEach-Object { "built $($_.Name): $([math]::Round($_.Length / 1MB, 1)) MB" }
