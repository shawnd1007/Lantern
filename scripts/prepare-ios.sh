#!/bin/sh
# Install the pinned Apple engine next to the Mobile build, as expected by Gradle.
set -eu
cd "$(dirname "$0")/.."
out=nuvio-engine/platform/apple
version=0.1.6
archive="nuvio-engine-apple-$version"
sha=f556718ec0fd122a61bc5408307b19fcd54397595954c46c6ff8db1e5a179421
if [ -f "$out/NuvioEngine.xcframework/ios-arm64/libCNuvioEngine.a" ] &&
   [ -f "$out/NuvioEngine.xcframework/ios-arm64_x86_64-simulator/libCNuvioEngine.a" ]; then
    echo "Apple engine is installed."
    exit 0
fi
mkdir -p "$out"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
url="https://github.com/NuvioMedia/nuvio-engine/releases/download/v$version/$archive.zip"
curl -fsSL --retry 3 "$url" -o "$tmp/engine.zip"
echo "$sha  $tmp/engine.zip" | shasum -a 256 -c -
ditto -x -k "$tmp/engine.zip" "$tmp/extracted"
ditto "$tmp/extracted/$archive/NuvioEngine.xcframework" "$out/NuvioEngine.xcframework"
