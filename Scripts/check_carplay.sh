#!/bin/sh
set -eu
if [ "$#" -ne 1 ]; then
    echo "Usage: sh Scripts/check_carplay.sh <booted-simulator-UUID>" >&2
    exit 1
fi
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
. "$root/Scripts/streaming_check_support.sh"
bmusic_prepare_streaming_checks "$root" iphonesimulator
check_dir=$(mktemp -d "${TMPDIR:-/tmp}/bmusic-carplay-check.XXXXXX")
trap 'rm -rf "$check_dir"' EXIT
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
xcrun --sdk iphonesimulator swiftc -parse-as-library \
    -target "$(uname -m)-apple-ios26.0-simulator" -sdk "$sdk" \
    -module-cache-path "$check_dir/module-cache" \
    -I "$bmusic_streaming_products" -L "$bmusic_streaming_products" -lAudioStreaming \
    "$root/BMusic/BMusicProgressiveAudio.swift" "$root/BMusic/BMusicStreamPlayer.swift" \
    "$root/BMusic/BMusicAudioEngine.swift" "$root/BMusic/NativeAudioPlayer.swift" \
    "$root/BMusic/CookieStore.swift" "$root/BMusic/BiliApiClient.swift" \
    "$root/BMusic/BiliLoginClient.swift" "$root/BMusic/ContentView.swift" \
    "$root/BMusic/BMusicCarPlay.swift" "$root/Tests/BMusicCarPlayChecks.swift" \
    -o "$check_dir/carplay-check"
xcrun simctl spawn "$1" "$check_dir/carplay-check"
