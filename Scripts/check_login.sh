#!/bin/sh
set -eu
if [ "$#" -ne 1 ]; then
    echo "Usage: sh Scripts/check_login.sh <booted-simulator-UUID>" >&2
    exit 1
fi
bmusic_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
bmusic_check_dir=$(mktemp -d "${TMPDIR:-/tmp}/bmusic-login-check.XXXXXX")
trap 'rm -rf "$bmusic_check_dir"' EXIT
bmusic_sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
xcrun --sdk iphonesimulator swiftc -parse-as-library \
    -target "$(uname -m)-apple-ios26.0-simulator" -sdk "$bmusic_sdk" \
    -module-cache-path "$bmusic_check_dir/module-cache" \
    "$bmusic_root/BMusic/CookieStore.swift" \
    "$bmusic_root/BMusic/BiliLoginClient.swift" \
    "$bmusic_root/Tests/BMusicLoginChecks.swift" \
    -o "$bmusic_check_dir/login-check"
xcrun simctl spawn "$1" "$bmusic_check_dir/login-check"
