# Builds TinyASR as a static library for the app to link. Needs Rust and the MSVC build tools.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$source = Join-Path $root 'build\tinyasr'
$lib = Join-Path $root 'app\native\lib'
New-Item -ItemType Directory -Force $lib | Out-Null

# Keep the paths of the machine that builds a release out of the program.
$cargo = if ($env:CARGO_HOME) { $env:CARGO_HOME } else { Join-Path $env:USERPROFILE '.cargo' }
$sysroot = (& rustc --print sysroot).Trim()
$flags = @("--remap-path-prefix=$source=tinyasr", "--remap-path-prefix=$cargo=cargo", "--remap-path-prefix=$sysroot=rust")
$env:CARGO_ENCODED_RUSTFLAGS = ($flags + '-Ctarget-feature=+crt-static') -join [char]0x1f

Push-Location $source
try {
    $ErrorActionPreference = 'Continue'
    & cargo rustc --release --lib --features c-api --crate-type staticlib --target-dir (Join-Path $root 'build\cargo')
    if ($LASTEXITCODE -ne 0) { throw "cargo failed with exit code $LASTEXITCODE" }
} finally { Pop-Location }
Copy-Item -Force (Join-Path $root 'build\cargo\release\tinyasr.lib') $lib
Write-Output "built app/native/lib/tinyasr.lib"
