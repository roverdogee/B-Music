#!/bin/sh
set -eu
bmusic_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
. "$bmusic_root/Scripts/streaming_check_support.sh"
bmusic_prepare_streaming_checks "$bmusic_root" macosx
bmusic_check_dir=$(mktemp -d "${TMPDIR:-/tmp}/bmusic-audio-check.XXXXXX")
trap 'rm -rf "$bmusic_check_dir"' EXIT
swiftc -parse-as-library -target "$(uname -m)-apple-macos15.0" -module-cache-path "$bmusic_check_dir/module-cache" \
    -I "$bmusic_streaming_products" -L "$bmusic_streaming_products" -lAudioStreaming \
    "$bmusic_root/BMusic/BMusicProgressiveAudio.swift" "$bmusic_root/BMusic/BMusicStreamPlayer.swift" \
    "$bmusic_root/BMusic/BMusicAudioEngine.swift" \
    "$bmusic_root/Tests/BMusicAudioEngineChecks.swift" \
    -o "$bmusic_check_dir/audio-check"
"$bmusic_check_dir/audio-check"
