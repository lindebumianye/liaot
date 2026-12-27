# One-click build of the portable (no-install) Windows desktop bundle.
# Run from anywhere:  powershell -ExecutionPolicy Bypass -File build_portable.ps1
$ErrorActionPreference = 'Stop'

$project = Split-Path -Parent $PSScriptRoot
$src     = Join-Path $project 'build\windows\x64\runner\Release'
$distDir = Join-Path $PSScriptRoot 'dist'
$dist    = Join-Path $distDir 'AIChat_Portable'
$zip     = Join-Path $PSScriptRoot 'AIChat_Portable.zip'
$exe     = 'ai_chat_starter.exe'

Write-Host '[1/5] flutter pub get'
Push-Location $project
try {
    & flutter pub get
    if ($LASTEXITCODE -ne 0) { throw 'flutter pub get failed' }

    Write-Host '[2/5] ensure windows runner exists'
    & flutter create --platforms=windows . | Out-Null

    Write-Host '[3/5] flutter build windows --release'
    & flutter build windows --release
    if ($LASTEXITCODE -ne 0) { throw 'release build failed' }
} finally {
    Pop-Location
}

if (-not (Test-Path (Join-Path $src $exe))) {
    throw "Cannot find $exe in $src"
}

Write-Host '[4/5] copy green/portable bundle'
New-Item -ItemType Directory -Force -Path $dist | Out-Null
Get-ChildItem -Path $dist -Force | Remove-Item -Recurse -Force
Copy-Item -Path (Join-Path $src '*') -Destination $dist -Recurse -Force
Copy-Item -Path (Join-Path $PSScriptRoot 'Run.bat') -Destination $dist -Force
Copy-Item -Path (Join-Path $PSScriptRoot 'README.md') -Destination $dist -Force

Write-Host '[5/5] compress to zip'
if (Test-Path $zip) { Remove-Item $zip -Force }
Compress-Archive -Path $dist -DestinationPath $zip -CompressionLevel Optimal

Write-Host ''
Write-Host "Done: $zip"
Write-Host 'Unzip anywhere and double-click Run.bat. No installation required.'
