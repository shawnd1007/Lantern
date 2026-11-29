$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$project = Split-Path -Parent $PSScriptRoot
$cache = Join-Path $project '.cache'
$vendor = Join-Path $project 'vendor\mpv'
$asset = 'mpv-v0.42.0-dev-g33b4c0511-46143193469-x86_64-w64-mingw32-full.zip'
$checksum = '369f838bae623c5a2bcd552bd5b15ce9e574cb5db8f861b561237f9974caa736'
$archive = Join-Path $cache $asset

New-Item -ItemType Directory -Path $cache, $vendor -Force | Out-Null
if (-not (Test-Path -LiteralPath $archive)) {
    Invoke-WebRequest -Uri ('https://github.com/mpv-player/mpv/releases/download/git-release/' + $asset) -OutFile $archive
}
if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $checksum) {
    throw "mpv archive failed SHA-256 verification: $archive"
}
Expand-Archive -LiteralPath $archive -DestinationPath $vendor -Force
