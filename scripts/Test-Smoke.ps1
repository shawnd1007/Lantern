param(
    [Parameter(Mandatory)]
    [string] $FfmpegPath
)
$ErrorActionPreference = 'Stop'
$project = Split-Path -Parent $PSScriptRoot
$testRoot = Join-Path $project ('.cache\smoke-' + [guid]::NewGuid().ToString('N'))
$profile = Join-Path $testRoot 'profile'
New-Item -ItemType Directory -Path $testRoot, $profile | Out-Null
$video = Join-Path $testRoot 'matinee.mp4'
$hls = Join-Path $testRoot 'hls.m3u8'
$notice = Join-Path $testRoot 'provider-notice.mp4'
& $FfmpegPath -hide_banner -loglevel error -f lavfi -i 'testsrc2=size=640x360:rate=24' -f lavfi -i 'sine=frequency=440:sample_rate=48000' -f lavfi -i 'sine=frequency=550:sample_rate=48000' -t 24 -map 0:v -map 1:a -map 2:a -c:v libx264 -threads 2 -pix_fmt yuv420p -g 48 -c:a aac -metadata:s:a:0 language=fra -metadata:s:a:1 language=eng -disposition:a:0 default -disposition:a:1 0 -movflags +faststart $video
if ($LASTEXITCODE -ne 0) { throw 'Could not generate the MP4 fixture.' }
& $FfmpegPath -hide_banner -loglevel error -i $video -c copy -metadata 'title=Content unavailable' -movflags +faststart $notice
if ($LASTEXITCODE -ne 0) { throw 'Could not generate the provider notice fixture.' }
& $FfmpegPath -hide_banner -loglevel error -i $video -map 0:v -map 0:a:1 -c copy -hls_time 2 -hls_list_size 0 -f hls $hls
if ($LASTEXITCODE -ne 0) { throw 'Could not generate the HLS fixture.' }

$env:LANTERN_TEST_PROFILE = $profile
$env:LANTERN_TEST_FIXTURE = $testRoot
$env:ELECTRON_CACHE = Join-Path $project '.cache\electron'
$electron = Join-Path $project 'node_modules\.bin\electron.cmd'
Write-Output "Smoke output directory $testRoot"
& $electron $project --smoke-test
exit $LASTEXITCODE
