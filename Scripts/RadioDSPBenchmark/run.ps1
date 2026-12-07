$ErrorActionPreference = 'Stop'

$repo = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$core = Join-Path $repo 'Sources/CRadioHam/core'
$build = Join-Path $repo '.build/radio-dsp-benchmark'
New-Item -ItemType Directory -Force -Path $build | Out-Null
$dll = Join-Path $build 'radio-dsp-cpp.dll'

g++ -std=gnu++20 -D_USE_MATH_DEFINES -O3 -shared -static-libgcc -static-libstdc++ -pthread `
    -I (Join-Path $core 'include') (Join-Path $PSScriptRoot 'cpp.cpp') `
    (Join-Path $core 'src/dsp/dsp_compat.cpp') -o $dll
if ($LASTEXITCODE -ne 0) { throw "C++ benchmark build failed (exit $LASTEXITCODE)" }

cargo run --release --locked --manifest-path (Join-Path $PSScriptRoot 'Cargo.toml') --target-dir $build -- $dll
if ($LASTEXITCODE -ne 0) { throw "DSP benchmark failed (exit $LASTEXITCODE)" }
