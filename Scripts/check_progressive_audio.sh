#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
. "$root/Scripts/streaming_check_support.sh"
bmusic_prepare_streaming_checks "$root" macosx
check_dir=$(mktemp -d "${TMPDIR:-/tmp}/bmusic-progressive-check.XXXXXX")
server_pid=
trap 'if [ -n "$server_pid" ]; then kill "$server_pid" 2>/dev/null || true; wait "$server_pid" 2>/dev/null || true; fi; rm -rf "$check_dir"' EXIT
ffmpeg -hide_banner -loglevel error -f lavfi -i 'sine=frequency=440:duration=400' \
    -ac 2 -ar 44100 -c:a aac -b:a 128k -movflags +faststart "$check_dir/audio.m4a"
ffmpeg -hide_banner -loglevel error -i "$check_dir/audio.m4a" -c copy "$check_dir/tail.m4a"
ffmpeg -hide_banner -loglevel error -i "$check_dir/audio.m4a" -c copy \
    -movflags +empty_moov+frag_keyframe+default_base_moof "$check_dir/fragmented.m4a"
python3 "$root/Tests/progressive_audio_server.py" "$check_dir" > "$check_dir/port" 2> "$check_dir/server.log" &
server_pid=$!
attempt=0
while [ ! -s "$check_dir/port" ]; do
    attempt=$((attempt + 1))
    if [ "$attempt" -gt 100 ]; then echo 'Fixture server failed to start' >&2; exit 1; fi
    sleep 0.1
done
xcrun swiftc -parse-as-library -target "$(uname -m)-apple-macos15.0" \
    -I "$bmusic_streaming_products" -L "$bmusic_streaming_products" -lAudioStreaming \
    -module-cache-path "$check_dir/modules" \
    "$root/BMusic/BMusicProgressiveAudio.swift" "$root/BMusic/BMusicStreamPlayer.swift" \
    "$root/BMusic/BMusicAudioEngine.swift" "$root/Tests/BMusicProgressiveAudioChecks.swift" \
    -o "$check_dir/check"
"$check_dir/check" "http://127.0.0.1:$(cat "$check_dir/port")" "$check_dir"
if [ "$#" -eq 1 ]; then
    bmusic_prepare_streaming_checks "$root" iphonesimulator
    sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
    xcrun --sdk iphonesimulator swiftc -parse-as-library -target "$(uname -m)-apple-ios26.0-simulator" -sdk "$sdk" \
        -I "$bmusic_streaming_products" -L "$bmusic_streaming_products" -lAudioStreaming \
        -module-cache-path "$check_dir/sim-modules" \
        "$root/BMusic/BMusicProgressiveAudio.swift" "$root/BMusic/BMusicStreamPlayer.swift" \
        "$root/BMusic/BMusicAudioEngine.swift" "$root/BMusic/NativeAudioPlayer.swift" \
        "$root/Tests/BMusicStreamingSessionChecks.swift" -o "$check_dir/session-check"
    xcrun simctl bootstatus "$1" -b
    xcrun simctl spawn "$1" "$check_dir/session-check" "http://127.0.0.1:$(cat "$check_dir/port")"
fi
