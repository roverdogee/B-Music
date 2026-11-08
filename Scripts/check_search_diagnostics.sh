#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
check_dir=$(mktemp -d "${TMPDIR:-/tmp}/bmusic-search-check.XXXXXX")
trap 'rm -rf "$check_dir"' EXIT
xcrun swiftc -parse-as-library \
    -module-cache-path "$check_dir/module-cache" \
    "$root/BMusic/BiliApiClient.swift" \
    "$root/Tests/BMusicSearchDiagnosticsChecks.swift" \
    -o "$check_dir/search-check"
"$check_dir/search-check"
