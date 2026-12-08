#!/bin/sh

# Compile the pinned package for standalone checks without replacing it with test stubs.
bmusic_prepare_streaming_checks() {
    stream_root=$1
    stream_platform=$2
    stream_cache="${TMPDIR:-/tmp}/bmusic-streaming-check-deps-1.3.0-bmusic3-$(uname -m)"
    bmusic_streaming_products="$stream_cache/$stream_platform"
    mkdir -p "$bmusic_streaming_products"
    if [ ! -f "$bmusic_streaming_products/libAudioStreaming.a" ]; then
        if [ "$stream_platform" = "macosx" ]; then
            stream_target="$(uname -m)-apple-macos15.0"
        else
            stream_target="$(uname -m)-apple-ios26.0-simulator"
        fi
        stream_sdk=$(xcrun --sdk "$stream_platform" --show-sdk-path)
        find "$stream_root/Vendor/AudioStreaming/AudioStreaming" -type f -name '*.swift' -print \
            > "$bmusic_streaming_products/sources"
        set --
        while IFS= read -r stream_source; do set -- "$@" "$stream_source"; done \
            < "$bmusic_streaming_products/sources"
        xcrun --sdk "$stream_platform" swiftc -parse-as-library -swift-version 5 -emit-library -static -emit-module \
            -module-name AudioStreaming -target "$stream_target" -sdk "$stream_sdk" \
            -module-cache-path "$bmusic_streaming_products/module-cache" \
            -emit-module-path "$bmusic_streaming_products/AudioStreaming.swiftmodule" \
            "$@" -o "$bmusic_streaming_products/libAudioStreaming.a"
    fi
}
