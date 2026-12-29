# Downloads the compilers at fixed versions into build\toolchain: Blood and LLVM, about 400 MB. Every
# file is checked before it is used. On your own computer you can install both in the usual way
# instead. Needs zstd (winget install Meta.Zstandard).
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$root = Split-Path $PSScriptRoot
$tools = Join-Path $root 'build\toolchain'
New-Item -ItemType Directory -Force $tools | Out-Null
$parts = @(
    @{ Name = 'blood'; Hash = '99ce754484151e748bb0a02d67c5e2889c25ba56f1b1a805a28bc4d96d3f3cbb'
       Url = 'https://github.com/anomalyco/blood/releases/download/v0.0.26/blood-0.0.26-windows-x86_64.zip'; Has = 'bin\blood.exe' }
    @{ Name = 'llvm'; Hash = '525654af41500b4ead89a02f1657d23fc1351ffb3950a936155fd19bf77c5322'
       Url = 'https://github.com/llvm/llvm-project/releases/download/llvmorg-23.1.7/clang%2Bllvm-23.1.7-x86_64-pc-windows-msvc.tar.zst'; Has = 'bin\clang.exe'; Strip = 1
       # Of LLVM only these are needed.
       Only = @('*/bin/clang.exe', '*/bin/clang-cl.exe', '*/bin/lld-link.exe', '*/bin/lld.exe', '*/bin/llvm-ar.exe', '*/bin/llvm-lib.exe', '*/bin/llvm-rc.exe', '*/bin/LLVM-C.dll', '*/lib/clang/*') }
)
foreach ($part in $parts) {
    $target = Join-Path $tools $part.Name
    $has = Join-Path $target $part.Has
    if (Test-Path $has) { continue }
    New-Item -ItemType Directory -Force $target | Out-Null
    $file = Join-Path $tools ([Uri]::UnescapeDataString(($part.Url -split '/')[-1]))
    & curl.exe -sSfL --retry 3 -o $file $part.Url
    if ($LASTEXITCODE -ne 0) { throw "Could not download $($part.Url)" }
    if ((Get-FileHash $file -Algorithm SHA256).Hash -ne $part.Hash) { throw "Checksum mismatch: $file" }
    $tar = "$env:SystemRoot\System32\tar.exe"
    if ($file -like '*.zst') {
        # Packed with a window larger than tar's own zstd accepts.
        $only = ($part.Only | ForEach-Object { "`"$_`"" }) -join ' '
        & cmd /c "zstd -dcq --long=31 `"$file`" | `"$tar`" -xf - -C `"$target`" --strip-components $($part.Strip) $only"
    } else {
        & $tar -xf $file -C $target
    }
    if ($LASTEXITCODE -ne 0) { throw "Could not unpack $file" }
    if (-not (Test-Path $has)) {
        # The archive may hold everything in one more folder.
        $inner = Get-ChildItem $target -Directory | Where-Object { Test-Path (Join-Path $_.FullName $part.Has) } | Select-Object -First 1
        if (-not $inner) { throw "$($part.Has) is missing from $file" }
        Get-ChildItem $inner.FullName | Move-Item -Destination $target
    }
    "unpacked $($part.Name)"
}
