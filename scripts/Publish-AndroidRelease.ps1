#requires -Version 7
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidatePattern('^\d+\.\d+\.\d+$')][string]$Version,
    [Parameter(Mandatory)][ValidatePattern('^[a-fA-F0-9]{40}$')][string]$Commit,
    [Parameter(Mandatory)][string]$Apk,
    [Parameter(Mandatory)][ValidatePattern('^[a-fA-F0-9]{64}$')][string]$Sha256,
    [Parameter(Mandatory)][string]$BuildTools,
    [string]$NotesFile,
    [switch]$Publish
)

$ErrorActionPreference = 'Stop'
$repo = 'shawnd1007/Lantern'
$api = "https://api.github.com/repos/$repo"
$public = "https://github.com/$repo/releases/download"
$checkout = Split-Path $PSScriptRoot
$tag = "android-v$Version"
$versionFile = "Lantern-Player-$Version-android.apk"
$channel = 'android-stable'
$channelFile = 'Lantern-Player.apk'
$officialCertificate = '29e96306980c8751d70fd352b6766372745d1a7801e830d674b8a6a7b6a3b03e'
$Commit = $Commit.ToLowerInvariant()
$Sha256 = $Sha256.ToLowerInvariant()
$file = Get-Item -LiteralPath $Apk
if ($file.PSIsContainer -or !($file.Length) -or (Get-FileHash -LiteralPath $file.FullName).Hash -ne $Sha256) {
    throw 'Expected APK checksum does not match the local file.'
}
$checked = & (Join-Path $BuildTools 'apksigner.bat') verify --print-certs $file.FullName
if ($LASTEXITCODE -ne 0 -or @($checked -match '^Signer #\d+ certificate SHA-256 digest:').Count -ne 1 -or
    $checked -notcontains "Signer #1 certificate SHA-256 digest: $officialCertificate") {
    throw 'APK is not signed with the Lantern Android release certificate.'
}
& (Join-Path $BuildTools 'zipalign.exe') -c -P 16 4 $file.FullName
if ($LASTEXITCODE -ne 0) { throw 'APK alignment verification failed.' }
$manifest = & (Join-Path $BuildTools 'aapt.exe') dump badging $file.FullName
if ($LASTEXITCODE -ne 0) { throw 'Could not inspect the APK manifest.' }
$package = @($manifest -match '^package:')[0]
if ($package -notmatch "^package: name='org\.lanternplayer\.android' versionCode='(\d+)' versionName='([^']+)'") {
    throw 'APK has the wrong application ID or no version.'
}
$versionCode = [int]$Matches[1]
$versionName = $Matches[2]
if ($versionName -ne "$Version-android.$versionCode") { throw 'APK version does not match this release.' }
$gradle = (git -C $checkout show ($Commit + ':android/app/build.gradle')) -join [Environment]::NewLine
if ($LASTEXITCODE -ne 0 -or $gradle -notmatch "(?m)^\s*versionCode\s+$versionCode\s*$" -or
    $gradle -notmatch ("(?m)^\s*versionName\s+'" + [regex]::Escape($versionName) + "'\s*$")) {
    throw 'Android version in the source commit does not match the signed APK.'
}
Write-Host "Verified Android $Version (code $versionCode), $($file.Length) bytes, SHA-256 $Sha256."
if (!$Publish) { Write-Host 'Local verification only. No release was changed.'; return }
if (!$NotesFile) { throw 'Publishing requires -NotesFile with the highlights of this release.' }
$notes = (Get-Content -LiteralPath $NotesFile -Raw).Trim()
if (!$notes) { throw 'Release notes are empty.' }

# API requests may only target this repository on the two official GitHub API hosts.
# The public download client below is separate and has no credentials.
function Invoke-LanternReleaseApi {
    param([string]$Method, [string]$Path, [hashtable]$Body, [string]$Upload, [switch]$AllowMissing)
    if (!$Path.StartsWith('/')) { throw 'Expected a repository-relative API path.' }
    $uri = $api + $Path
    $options = @{ Method = $Method; Headers = $headers; MaximumRedirection = 0; ErrorAction = 'Stop' }
    if ($Upload) {
        $uri = "https://uploads.github.com/repos/$repo" + $Path
        $options.ContentType = 'application/vnd.android.package-archive'
        $options.InFile = $Upload
    } elseif ($Body) {
        $options.ContentType = 'application/json; charset=utf-8'
        $options.Body = $Body | ConvertTo-Json -Depth 6 -Compress
    }
    try { Invoke-RestMethod -Uri $uri @options } catch {
        if ($AllowMissing -and [int]$_.Exception.Response.StatusCode -eq 404) { return $null }
        throw
    }
}
function Find-LanternRelease {
    param([string]$ReleaseTag)
    $found = Invoke-LanternReleaseApi GET "/releases/tags/$ReleaseTag" -AllowMissing
    if ($found) { return $found }
    # A draft can exist before the corresponding Git tag has been created.
    for ($page = 1; ; $page++) {
        $batch = @(Invoke-LanternReleaseApi GET "/releases?per_page=100&page=$page" | Write-Output)
        $found = @($batch | Where-Object tag_name -eq $ReleaseTag)
        if ($found.Count) { return $found[0] }
        if ($batch.Count -lt 100) { return $null }
    }
}
function Get-LanternDraftOrRelease {
    param([string]$ReleaseTag, [string]$Title, [string]$Text)
    $found = Find-LanternRelease $ReleaseTag
    if (!$found) {
        $found = Invoke-LanternReleaseApi POST '/releases' @{
            tag_name = $ReleaseTag; target_commitish = $Commit; name = $Title; body = $Text
            draft = $true; prerelease = $false; make_latest = 'false'
        }
    }
    if ($found.prerelease -or ($found.immutable -and $ReleaseTag -eq $channel)) {
        throw "Release $ReleaseTag is a prerelease or is locked against channel updates."
    }
    return $found
}
function Test-LanternAsset {
    param($Asset)
    return ($Asset -and $Asset.state -eq 'uploaded' -and $Asset.size -eq $file.Length -and $Asset.digest -eq "sha256:$Sha256")
}
function Add-LanternApk {
    param($Release, [string]$Name)
    $asset = Invoke-LanternReleaseApi POST "/releases/$($Release.id)/assets?name=$Name" -Upload $file.FullName
    if (!(Test-LanternAsset $asset)) { throw "Uploaded $Name did not match the expected size or digest." }
    return $asset
}
function Rename-LanternAsset {
    param($Asset, [string]$Name)
    $renamed = Invoke-LanternReleaseApi PATCH "/releases/assets/$($Asset.id)" @{ name = $Name }
    if ($renamed.name -ne $Name -or $renamed.id -ne $Asset.id) { throw "Asset rename to $Name failed." }
    return $renamed
}
function Test-LanternPublicDownload {
    param([string]$URL)
    $http = [Net.Http.HttpClient]::new()
    try {
        for ($try = 1; $try -le 5; $try++) {
            $response = $hash = $stream = $null
            try {
                # A fresh query avoids a stale cached redirect while the CDN propagates an alias change.
                $challenge = [Guid]::NewGuid().ToString('N')
                $response = $http.GetAsync("$URL" + "?verify=$challenge", [Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult()
                $null = $response.EnsureSuccessStatusCode()
                $stream = $response.Content.ReadAsStream()
                $hash = [Security.Cryptography.SHA256]::Create()
                if ([Convert]::ToHexString($hash.ComputeHash($stream)) -ne $Sha256) { throw 'Public APK digest mismatch.' }
                return
            } catch {
                if ($try -eq 5) { throw }
                Start-Sleep -Seconds (2 * $try)
            } finally {
                if ($stream) { $stream.Dispose() }; if ($hash) { $hash.Dispose() }; if ($response) { $response.Dispose() }
            }
        }
    } finally { $http.Dispose() }
}
function Confirm-LanternVersionTag {
    param([switch]$Required)
    $lines = @(git -C $checkout ls-remote --exit-code --tags "https://github.com/$repo.git" "refs/tags/$tag" "refs/tags/$tag^{}")
    if ($LASTEXITCODE -eq 2 -and !$Required) { return }
    if ($LASTEXITCODE -ne 0 -or $lines.Count -eq 0 -or ($lines[-1] -split '\s+')[0] -ne $Commit) {
        throw "Version tag $tag does not resolve to the verified source commit."
    }
}

$priorPrompt = $env:GIT_TERMINAL_PROMPT
$priorInteractive = $env:GCM_INTERACTIVE
$headers = @{ Accept = 'application/vnd.github+json'; 'User-Agent' = 'Lantern-Android-Release'; 'X-GitHub-Api-Version' = '2022-11-28' }
try {
    $env:GIT_TERMINAL_PROMPT = '0'
    $env:GCM_INTERACTIVE = 'never'
    if ($env:GH_TOKEN) { $headers.Authorization = 'Bearer ' + $env:GH_TOKEN }
    else {
        $request = "protocol=https","host=github.com","path=$repo.git","","" -join [char]10
        $credential = $request | git -C $checkout credential fill
        if ($LASTEXITCODE -ne 0) { throw 'No GitHub publishing credential is available.' }
        $entry = @($credential -like 'password=*')[0]
        if (!$entry) { throw 'No GitHub publishing credential is available.' }
        $headers.Authorization = 'Bearer ' + $entry.Substring(9)
        $entry = $credential = $null
    }
    $comparison = Invoke-LanternReleaseApi GET "/compare/$Commit...android-public"
    if ($comparison.status -notin 'identical','ahead') { throw 'The commit must be on the public Android branch.' }
    Confirm-LanternVersionTag
    $latest = Invoke-LanternReleaseApi GET '/releases/latest'
    if ($latest.tag_name -notmatch '^v\d+\.\d+\.\d+$' -or $latest.assets.name -notcontains 'latest.yml') {
        throw 'Expected the latest GitHub release to contain the Windows updater manifest.'
    }
    $channelTitle = 'Lantern Player for Android and TV · Stable download'
    $aliasUrl = "$public/$channel/$channelFile"
    $versionUrl = "$public/$tag/$versionFile"
    $marker = "<!-- lantern-android-stable version=$Version code=$versionCode sha256=$Sha256 -->"
    $channelBody = @(
        "Download the [current signed Android APK]($aliasUrl) for phones, tablets, Android TV and compatible Fire TV devices."
        "On Fire TV, enter [**1999708**](https://aftv.news/1999708) in Downloader to get the current stable APK."
        "This address stays the same for future stable Android releases. Install over an existing copy to keep your Library and settings."
        "Current version: [$Version](https://github.com/$repo/releases/tag/$tag) (Android version code $versionCode)."
        "SHA-256: $Sha256"
        $marker
    ) -join ([Environment]::NewLine * 2)

    # Prevent an accidental downgrade or publishing different bits under the same version.
    $existing = Find-LanternRelease $channel
    if ($existing -and !$existing.draft) {
        if ($existing.body -notmatch '<!-- lantern-android-stable version=(\d+\.\d+\.\d+) code=(\d+) sha256=([0-9a-f]{64}) -->') {
            throw 'Existing stable release has no recognized Android version marker. Inspect its assets before adopting it.'
        }
        $oldVersion = [version]$Matches[1]; $oldCode = [int]$Matches[2]; $oldHash = $Matches[3]
        if (([version]$Version -le $oldVersion -or $versionCode -le $oldCode) -and
            !([version]$Version -eq $oldVersion -and $versionCode -eq $oldCode -and $Sha256 -eq $oldHash)) {
            throw 'The stable APK version and version code must advance together.'
        }
    }
    $vr = Get-LanternDraftOrRelease $tag "Lantern Player $Version for Android and TV" $notes
    if ($vr.draft -and $vr.target_commitish -ne $Commit) { throw 'Existing draft targets a different commit.' }
    $va = @($vr.assets | Where-Object name -eq $versionFile)[0]
    if (!$va) {
        if (!$vr.draft) { throw 'Published versioned release is missing its expected APK. Inspect the release first.' }
        $va = Add-LanternApk $vr $versionFile
    }
    if (!(Test-LanternAsset $va)) { throw 'Versioned asset already exists with different content.' }
    if ($vr.draft) {
        $vr = Invoke-LanternReleaseApi PATCH "/releases/$($vr.id)" @{ draft = $false; prerelease = $false; make_latest = 'false' }
    }
    Confirm-LanternVersionTag -Required
    Test-LanternPublicDownload $versionUrl

    $rolling = Get-LanternDraftOrRelease $channel $channelTitle $channelBody
    if ($existing -and $rolling.body -ne $existing.body) { throw 'Stable release changed during publication. Retry.' }
    if (!$existing -and !$rolling.draft) { throw 'A concurrent publisher created the stable release. Retry.' }
    $current = @($rolling.assets | Where-Object name -eq $channelFile)[0]
    $backup = $candidate = $null
    $stageName = "Lantern-Player-next-$Sha256.apk"
    if (!(Test-LanternAsset $current)) {
        if ($rolling.draft -and !$current) {
            $current = Add-LanternApk $rolling $channelFile
        } else {
            $candidate = @($rolling.assets | Where-Object name -eq $stageName)[0]
            if (!$candidate) { $candidate = Add-LanternApk $rolling $stageName }
            if (!(Test-LanternAsset $candidate)) { throw 'Staged APK digest does not match.' }
            if ($current) { $backup = Rename-LanternAsset $current "Lantern-Player-previous-$($current.id).apk" }
        }
    }
    try {
        if ($candidate) { $null = Rename-LanternAsset $candidate $channelFile }
        if ($rolling.draft) {
            $rolling = Invoke-LanternReleaseApi PATCH "/releases/$($rolling.id)" @{ draft = $false; prerelease = $false; make_latest = 'false' }
        }
        Test-LanternPublicDownload $aliasUrl
    } catch {
        if ($backup) {
            # A failed PATCH can have succeeded on GitHub even if its response was lost.
            $actual = Invoke-LanternReleaseApi GET "/releases/assets/$($candidate.id)"
            if ($actual.name -eq $channelFile) { $null = Rename-LanternAsset $actual $stageName }
            $null = Rename-LanternAsset $backup $channelFile
        }
        throw
    }
    $rolling = Invoke-LanternReleaseApi PATCH "/releases/$($rolling.id)" @{
        name = $channelTitle; body = $channelBody; draft = $false; prerelease = $false; make_latest = 'false'
    }
    $served = @($rolling.assets | Where-Object name -eq $channelFile)[0]
    if (!(Test-LanternAsset $served) -or $rolling.draft -or $rolling.prerelease) { throw 'Stable release verification failed.' }
    $latest = Invoke-LanternReleaseApi GET '/releases/latest'
    if ($latest.tag_name -notmatch '^v\d+\.\d+\.\d+$' -or $latest.assets.name -notcontains 'latest.yml') {
        throw 'Windows is not the latest release. Check the Windows update channel.'
    }
    if ($backup) { $null = Invoke-LanternReleaseApi DELETE "/releases/assets/$($backup.id)" }
    [pscustomobject]@{ VersionedApk = $versionUrl; StableApk = $aliasUrl; SHA256 = $Sha256; WindowsLatest = $latest.tag_name }
} finally {
    $headers.Remove('Authorization')
    $entry = $credential = $null
    $env:GIT_TERMINAL_PROMPT = $priorPrompt
    $env:GCM_INTERACTIVE = $priorInteractive
}
