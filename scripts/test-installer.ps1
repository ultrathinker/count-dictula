# Installs the program from dist, tries it out and uninstalls it again. Meant for a clean machine such as
# a CI runner: it refuses to run where Count Dictula is already installed or used.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$setup = (Get-ChildItem (Join-Path $root 'dist') -Filter 'count-dictula-*-setup.exe' | Select-Object -First 1).FullName
$app = Join-Path $env:LOCALAPPDATA 'Programs\Count Dictula'
$exe = Join-Path $app 'count-dictula.exe'
$run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$uninstall = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{6E0E6B0B-6C0D-4C55-9C1E-3D1C7A0B2F41}_is1'
if ((Test-Path $app) -or (Test-Path (Join-Path $env:APPDATA 'Count Dictula')) -or (Get-Process count-dictula -ErrorAction SilentlyContinue)) { throw 'Count Dictula is in use on this computer.' }

function Assert($ok, $what) { if (-not $ok) { throw "FAILED: $what" }; "ok: $what" }
function Autostart { (Get-ItemProperty $run -ErrorAction SilentlyContinue).'Count Dictula' }
$log = Join-Path $root 'build\setup.log'
function Install {
    $code = (Start-Process $setup -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/LOG=`"$log`"" -PassThru -Wait).ExitCode
    if ($code -ne 0) { Get-Content $log -Tail 25 | Write-Host }
    $code
}
function Running { @(Get-Process count-dictula -ErrorAction SilentlyContinue).Count }

Assert ((Install) -eq 0) 'installs without administrator rights'
foreach ($name in 'count-dictula.exe', 'models\en-ru-uk.tzf', 'models\silero_vad.onnx', 'models\tinylid.bin', 'tray-busy.ico', 'tray-listening.ico', 'licenses\TinyASR.txt', 'licenses\Third-party notices.txt') {
    Assert (Test-Path (Join-Path $app $name)) "$name is there"
}
Assert ((Autostart) -eq "`"$exe`" --tray") 'starts with Windows'
Assert (Test-Path $uninstall) 'is listed among the installed apps'

# A voice of Windows says a sentence, the installed program writes it down.
Add-Type -AssemblyName System.Speech
$wav = Join-Path $root 'build\sentence.wav'
$voice = New-Object System.Speech.Synthesis.SpeechSynthesizer
$format = New-Object System.Speech.AudioFormat.SpeechAudioFormatInfo 16000, Sixteen, Mono
$voice.SetOutputToWaveFile($wav, $format)
$voice.Speak('Good evening. I will write down every word you say.')
$voice.Dispose()
$out = Join-Path $root 'build\sentence.txt'
$p = Start-Process $exe -ArgumentList '--transcribe', "`"$wav`"", 'en' -RedirectStandardOutput $out -PassThru -Wait
$text = Get-Content -Raw $out
Assert ($p.ExitCode -eq 0 -and $text -match 'write down every word') "recognizes speech: $text"

# Several times, because a copy that lets go of its files too late does so only now and then.
foreach ($pause in 5000, 3000, 2000) {
    Start-Process $exe -ArgumentList '--tray'
    Start-Sleep -Milliseconds $pause
    if ($pause -eq 5000) { Assert ((Running) -eq 1) 'stays in the tray' }
    Assert ((Install) -eq 0) "installs over a copy that has run for $pause ms"
    Assert ((Running) -eq 0) 'that copy has quit'
}

Start-Process $exe -ArgumentList '--tray'
Start-Sleep 5
$p = Start-Process (Join-Path $app 'unins000.exe') -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART' -PassThru -Wait
Start-Sleep 3
Assert ($p.ExitCode -eq 0 -and (Running) -eq 0) 'uninstalls while running'
Assert (-not (Test-Path $app)) 'leaves no program files'
Assert (-not (Autostart) -and -not (Test-Path $uninstall)) 'leaves nothing in the registry'
