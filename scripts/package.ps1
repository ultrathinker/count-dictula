# Makes the installer and its checksum in dist. Run build.ps1 first. Needs Inno Setup 7 or 6.
param([string]$Folder = 'app', [string]$Iscc = '')
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$app = Join-Path $root "build\$Folder"
$dist = Join-Path $root 'dist'
$stage = Join-Path $root 'build\package'
$licenses = Join-Path $stage 'licenses'
New-Item -ItemType Directory -Force $dist, $licenses, (Join-Path $stage 'models') | Out-Null

$version = [regex]::Match((Get-Content -Raw (Join-Path $root 'app\package.blood')), 'version: "([\d.]+)"').Groups[1].Value
if (-not $version) { throw 'No version in app\package.blood' }
if (-not $Iscc) {
    $found = Get-Command ISCC.exe -ErrorAction SilentlyContinue
    $places = @($(if ($found) { $found.Source })) + @("$env:ProgramFiles\Inno Setup 7\ISCC.exe", "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:LOCALAPPDATA\Programs\Inno Setup 7\ISCC.exe")
    $Iscc = $places | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
    if (-not $Iscc) { throw 'Inno Setup was not found. Give its compiler with -Iscc.' }
}

# Exactly these files, whatever else lies in the build folder.
foreach ($name in 'count-dictula.exe', 'tray-listening.ico', 'tray-busy.ico', 'models\en-ru-uk.tzf', 'models\silero_vad.onnx', 'models\tinylid.bin') {
    Copy-Item -Force (Join-Path $app $name) (Join-Path $stage $name)
}
$blood = Split-Path (Split-Path (Get-Command blood).Source)
Copy-Item -Force (Join-Path $root 'LICENSE') (Join-Path $licenses 'Count Dictula.txt')
Copy-Item -Force (Join-Path $root 'THIRD-PARTY-NOTICES.md') (Join-Path $licenses 'Third-party notices.txt')
Copy-Item -Force (Join-Path $root 'build\tinyasr\LICENSE') (Join-Path $licenses 'TinyASR.txt')
Copy-Item -Force (Join-Path $root 'third_party\silero-vad.LICENSE') (Join-Path $licenses 'Silero VAD.txt')
Copy-Item -Force (Join-Path $root 'third_party\rust.LICENSE') (Join-Path $licenses 'Rust.txt')
Copy-Item -Force (Join-Path $blood 'LICENSE') (Join-Path $licenses 'Blood.txt')
Copy-Item -Force (Join-Path $blood 'THIRD-PARTY-NOTICES.md') (Join-Path $licenses 'Blood notices.txt')
Copy-Item -Force (Join-Path $blood 'UNICODE-LICENSE.txt') (Join-Path $licenses 'Unicode.txt')

& $Iscc /Q "/DVersion=$version" "/DSource=$stage" "/O$dist" (Join-Path $root 'installer\count-dictula.iss')
if ($LASTEXITCODE -ne 0) { throw "Inno Setup failed with exit code $LASTEXITCODE" }
$setup = Get-Item (Join-Path $dist "count-dictula-$version-setup.exe")
$sum = (Get-FileHash $setup -Algorithm SHA256).Hash.ToLower()
[IO.File]::WriteAllText((Join-Path $dist 'SHA256SUMS.txt'), "$sum  $($setup.Name)`n")
"packed $($setup.Name): $([math]::Round($setup.Length / 1MB, 1)) MB"
