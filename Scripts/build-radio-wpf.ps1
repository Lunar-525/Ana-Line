param([string]$SwiftRuntimeDirectory, [string]$OutputDirectory)

$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$output = if ($OutputDirectory) { [IO.Path]::GetFullPath($OutputDirectory) } else { Join-Path $repo '.build/wpf-radio/app' }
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
    dotnet build Windows/Radio.Wpf/AnaLine.Radio.Wpf.csproj -c Release -p:Platform=x64 -o $output
    if ($LASTEXITCODE -ne 0) { throw "WPF build failed (exit $LASTEXITCODE)" }

    $native = (New-Item -ItemType Directory -Force .build/wpf-radio/native).FullName
    $dll = Join-Path $output 'RadioWaterfalls.dll'
    $compile = @('/nologo', '/std:c++20', '/EHsc', '/O2', '/MT', '/DUNICODE', '/D_UNICODE', '/LD',
        'Windows/Radio.Wpf/Native/Waterfalls.cpp', "/Fo$native/Waterfalls.obj", "/Fe$dll",
        '/link', "/IMPLIB:$native/RadioWaterfalls.lib", 'user32.lib', 'd2d1.lib', 'dwrite.lib')
    & cl.exe @compile
    if ($LASTEXITCODE -ne 0) { throw "Direct2D waterfall build failed (exit $LASTEXITCODE)" }

    $server = Join-Path $output 'AnaLineRadioServer.exe'
    & cl.exe /nologo /std:c++20 /EHsc /O2 /MT /utf-8 /DNOMINMAX /DWIN32_LEAN_AND_MEAN `
        /D_CRT_SECURE_NO_WARNINGS Server/RadioServer/src/main.cpp Server/RadioServer/src/server.cpp `
        "/Fo$native/" "/Fe$server" /link ws2_32.lib
    if ($LASTEXITCODE -ne 0) { throw "Radio multiplayer server build failed (exit $LASTEXITCODE)" }
    Copy-Item -LiteralPath ThirdParty/Concentus/LICENSE -Destination (Join-Path $output 'Concentus-LICENSE.txt')
    Copy-Item -LiteralPath ThirdParty/NVorbis/LICENSE -Destination (Join-Path $output 'NVorbis-LICENSE.txt')

    $engine = Join-Path $output 'Engine'
    New-Item -ItemType Directory -Force -Path $engine | Out-Null
    Copy-Item -LiteralPath '.build/x86_64-unknown-windows-msvc/release/RadioWorker.exe' -Destination $engine
    Get-ChildItem -LiteralPath $SwiftRuntimeDirectory -Filter '*.dll' -File | Copy-Item -Destination $engine
    Write-Output (Join-Path $output 'AnaLine.Radio.Wpf.exe')
} finally {
    Pop-Location
}
