# Publishing a stable Android release

The [stable APK](https://github.com/shawnd1007/Lantern/releases/download/android-stable/Lantern-Player.apk) is the address to share on Android and Fire TV. Fire TV Downloader code [**1999708**](https://aftv.news/1999708) points to this address. Keep sharing the same number for future stable releases. The shortener [does not allow destination changes](https://go.aftvnews.com/p/faq/). Leave the earlier Preview 9 code out of new setup instructions.

Each Android version also has its own release and APK. For example, version 0.6.2 uses the tag `android-v0.6.2` and the filename `Lantern-Player-0.6.2-android.apk`. The separate `android-stable` release always uses `Lantern-Player.apk`. **Keep the tag and filename unchanged.** Its notes link to the exact versioned source and APK. The tag's source archive is from the creation of the channel. Use the linked versioned release for the source of the current APK.

## TV remote regression test

Run `GuideDeviceTest` on an empty, disposable Android TV emulator with the debug APK and its instrumentation APK installed. The test uses the first-run screen and writes synthetic history. Use a loopback HTTP server with byte ranges on port 18496. Serve a seekable 90-second H.264 MP4 at `/video.mp4`. Redirect `/reject` (HTTP 302) to `/static/infringing_file.mp4` serving a 45-second MP4. Both clips exceed the short-video threshold. The test checks that automatic playback reaches the 90-second clip. The test supplies the catalog and add-on responses in the WebView and uses native Media3 for playback.

```powershell
adb -s $serial reverse tcp:18496 tcp:18496
adb -s $serial shell am instrument -w -e class org.lanternplayer.android.GuideDeviceTest org.lanternplayer.android.test/androidx.test.runner.AndroidJUnitRunner
```

## Release procedure

1. On `android-public`, increase both the Android version and its integer version code in `android/app/build.gradle`. Record the user-visible changes in `CHANGELOG.md`. Commit and push the source. Build, lint, and test that commit. Sign the release APK using Lantern's existing Android production key. Keep the key, password, credential files, and configured user profiles outside the checkout.
2. Use PowerShell 7 on Windows with Git, a JDK, and Android Build Tools 35.0.0. Set `JAVA_HOME` to the JDK. The publisher uses the Git credential configured for `github.com/shawnd1007/Lantern`, or `GH_TOKEN` with release write access if supplied by the environment. Keep secrets out of shell arguments and logs.
3. Fill in the parameters below using the tested release artifact and its SHA-256. The notes file is public-facing Markdown with the changes for this version. Run the first command to check the APK locally. Review the result before running the second command.

```powershell
$release = @{
    Version    = '0.6.2'
    Commit     = (git rev-parse HEAD).Trim()
    Apk        = 'release/Lantern-Player-0.6.2-android.apk'
    Sha256     = '<SHA-256 of the tested, signed APK>'
    BuildTools = Join-Path $env:ANDROID_HOME 'build-tools/35.0.0'
    NotesFile  = 'release/android-release-notes.md'
}
./scripts/Publish-AndroidRelease.ps1 @release
./scripts/Publish-AndroidRelease.ps1 @release -Publish
```

The first command checks the production certificate, binary alignment, package ID, checksum, and the version in the APK and named commit. Publishing requires the commit to be on `android-public`. The helper stages and verifies the versioned release first, then checks a fresh public download of it before promoting those same bytes to the stable address. It checks downloads without credentials. Both Android releases use GitHub's “Set as latest” option turned off so the Windows updater can still find `latest.yml`.

Run one Android publication at a time. Repeating the same command with the same commit and signed APK is safe. An existing versioned APK with a different checksum blocks publication. A superseded version or version code cannot replace a newer stable release. Keep GitHub release immutability disabled for the rolling release so its asset can be refreshed.

## Interrupted promotions

The helper uploads the candidate before touching the live asset. When replacing an existing APK, it briefly renames the current asset, promotes the checked candidate, and verifies the public download. If promotion or verification fails, it attempts to restore the prior asset. The archived versioned APK remains available throughout.

If the process was stopped partway through a rename, rerun it with the exact same inputs. The fixed URL may briefly return 404 between renames. If manual recovery is necessary, compare release asset digests with the appropriate versioned APK. Restore the matching asset's name to `Lantern-Player.apk`, then rerun the helper to verify it and refresh release notes. Never replace a versioned APK, delete the stable release, or change a published version tag to repair the channel.
