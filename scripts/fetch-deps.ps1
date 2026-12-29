# Downloads TinyASR (Apache-2.0) at a fixed commit: its source, the speech model and the voice
# detector. Every file is checked against third_party/tinyasr.sums before it is used.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$commit = 'c2e03f26442ab2e4b9e14c3919a85eede2f86d84'
$root = Split-Path $PSScriptRoot
$source = Join-Path $root 'build\tinyasr'
$models = Join-Path $root 'build\models'
New-Item -ItemType Directory -Force $source, $models | Out-Null

foreach ($line in Get-Content (Join-Path $root 'third_party\tinyasr.sums')) {
    if (-not $line.Trim()) { continue }
    $hash, $name = $line -split '\s+', 2
    $target = Join-Path $source ($name -replace '/', '\')
    if ((Test-Path $target) -and (Get-FileHash $target -Algorithm SHA256).Hash -eq $hash) { continue }
    New-Item -ItemType Directory -Force (Split-Path $target) | Out-Null
    $part = "$target.part"
    Invoke-WebRequest "https://raw.githubusercontent.com/dkaraush/tinyasr/$commit/$name" -OutFile $part -UseBasicParsing
    if ((Get-FileHash $part -Algorithm SHA256).Hash -ne $hash) { throw "Checksum mismatch: $name" }
    Move-Item -Force $part $target
    Write-Output "fetched $name"
}

# The recognizer reads its models uncompressed.
foreach ($name in 'en-ru-uk.tzf', 'silero_vad.onnx', 'tinylid.bin') {
    $target = Join-Path $models $name
    if (Test-Path $target) { continue }
    $in = [IO.File]::OpenRead((Join-Path $source "models\$name.gz"))
    $out = [IO.File]::Create($target)
    try {
        $gzip = New-Object IO.Compression.GZipStream($in, [IO.Compression.CompressionMode]::Decompress)
        $gzip.CopyTo($out)
        $gzip.Dispose()
    } finally { $out.Dispose(); $in.Dispose() }
    Write-Output "unpacked $name"
}
