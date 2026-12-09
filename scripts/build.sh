#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Library/Developer/CommandLineTools}"
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$PWD/.build/engine}"
swift_build="${DOWNLOADVIDEO_SWIFT_BUILD:-$PWD/.build/swift}"
output="${DOWNLOADVIDEO_OUTPUT_DIR:-$PWD/Essai}"
# Redact builder-specific paths embedded in dependency diagnostics.
if [[ -z "${CARGO_ENCODED_RUSTFLAGS:-}" && -z "${RUSTFLAGS:-}" ]]; then
  export CARGO_ENCODED_RUSTFLAGS="--remap-path-prefix=$HOME=/build/user"
fi
cargo build --manifest-path engine/Cargo.toml --release --locked
# Use the installed SDK at link time, as Tracker and BackupVideo do. The
# minimum deployment target remains independent of the native appearance.
export SDKROOT="${SDKROOT:-$(xcrun --sdk macosx --show-sdk-path)}"
mkdir -p "$swift_build"
xcrun swiftc -O -parse-as-library -module-name DownloadVideo -swift-version 5 \
    -module-cache-path "$swift_build/ModuleCache" -sdk "$SDKROOT" \
    -target "$(uname -m)-apple-macosx14.0" Sources/DownloadVideo/*.swift -o "$swift_build/DownloadVideo"
mkdir -p "$output"
stage=$(mktemp -d "$output/.build.XXXXXX")
app="$stage/DownloadVideo.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources/fr.lproj"
cp "$swift_build/DownloadVideo" "$app/Contents/MacOS/DownloadVideo"
cp "$CARGO_TARGET_DIR/release/downloadvideo-engine" "$app/Contents/Helpers/"
xcrun swiftc -O -swift-version 5 -module-cache-path "$swift_build/ModuleCache" -sdk "$SDKROOT" \
    -target "$(uname -m)-apple-macosx14.0" Browser/main.swift Sources/DownloadVideo/BrowserURL.swift -o "$app/Contents/Helpers/downloadvideo-browser"
codesign --force --sign - "$app/Contents/Helpers/downloadvideo-browser"
cp -R Extension "$app/Contents/Resources/"
cp Resources/Info.plist "$app/Contents/"
cp Resources/{Outfit.ttf,Outfit-OFL.txt,icon.icns,DownloadVideoMark.png} "$app/Contents/Resources/"
codesign --force --sign - "$app/Contents/Helpers/downloadvideo-engine"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
if [[ -d "$output/DownloadVideo.app" ]]; then
    mv "$output/DownloadVideo.app" "$stage/previous.app"
fi
if ! mv "$app" "$output/DownloadVideo.app"; then
    if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" "$output/DownloadVideo.app"; fi
    exit 1
fi
if [[ -d "$stage/previous.app" ]]; then rm -r "$stage/previous.app"; fi
rmdir "$stage"
echo "$output/DownloadVideo.app"
