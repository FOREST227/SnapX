#!/bin/bash
# Synthetic interactions only. Never install, capture the desktop or use the normal app entry point.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
work=$(mktemp -d "${TMPDIR:-/tmp}/SnapX-benchmark.XXXXXXXX")
src="$repo/Sources"
swiftc -swift-version 6 -O -whole-module-optimization -parse-as-library -emit-module -module-name SnapXCore \
  -emit-module-path "$work/SnapXCore.swiftmodule" -emit-object "$src"/SnapXCore/*.swift -o "$work/core.o"
files=()
for file in "$src"/SnapX/*.swift; do
    case "$file" in */SnapXApp.swift|*/AppDelegate.swift) continue;; esac
    files+=("$file")
done
swiftc -swift-version 6 -O -whole-module-optimization -parse-as-library -D SNAPX_ISOLATED_TESTS \
    -I "$work" -module-name SnapX "$work/core.o" "${files[@]}" "$repo/Tests/Probes/InteractionBenchmark.swift" -o "$work/probe"
printf 'Built synthetic probe (run in the isolated acceptance environment): %s\n' "$work/probe"
