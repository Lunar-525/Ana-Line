param([switch]$Test)

$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path

Push-Location -LiteralPath $repo
try {
    cargo build --release --locked --target x86_64-pc-windows-msvc `
        --manifest-path Sources/RadioDSPRust/Cargo.toml --target-dir .build/radio-dsp/windows
    if ($LASTEXITCODE -ne 0) { throw "Rust DSP build failed (exit $LASTEXITCODE)" }

    if ($Test) {
        swift test -c release --build-system native
    } else {
        swift build -c release --build-system native
    }
    if ($LASTEXITCODE -ne 0) { throw "Swift Radio command failed (exit $LASTEXITCODE)" }
} finally {
    Pop-Location
}
