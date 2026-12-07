param([string]$SwiftRuntimeDirectory, [string]$OutputDirectory)

$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$output = if ($OutputDirectory) { [IO.Path]::GetFullPath($OutputDirectory) } else { Join-Path $repo '.build/winui-radio/app' }
if (!$SwiftRuntimeDirectory) {
    $swiftCore = Get-Command swiftCore.dll -ErrorAction SilentlyContinue
    if (!$swiftCore) { throw 'Set SwiftRuntimeDirectory to the x64 Swift runtime bin folder.' }
    $SwiftRuntimeDirectory = Split-Path -Parent $swiftCore.Source
}
if (!(Test-Path -LiteralPath (Join-Path $SwiftRuntimeDirectory 'swiftCore.dll'))) {
    throw 'The Swift runtime directory does not contain swiftCore.dll.'
}

Push-Location -LiteralPath $repo
try {
    & (Join-Path $PSScriptRoot 'build-radio-windows.ps1')
    dotnet build Windows/Radio/AnaLine.Radio.csproj -c Release -p:Platform=x64 -o $output
    if ($LASTEXITCODE -ne 0) { throw "WinUI build failed (exit $LASTEXITCODE)" }
    $engine = Join-Path $output 'Engine'
    New-Item -ItemType Directory -Force -Path $engine | Out-Null
    Copy-Item -LiteralPath '.build/x86_64-unknown-windows-msvc/release/RadioWorker.exe' -Destination $engine
    Get-ChildItem -LiteralPath $SwiftRuntimeDirectory -Filter '*.dll' -File | Copy-Item -Destination $engine
    Write-Output (Join-Path $output 'AnaLine.Radio.exe')
} finally {
    Pop-Location
}
