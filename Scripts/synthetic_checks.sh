#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
src="$root/Sources/SnapX"
probe="$root/Tests/Probes"
work=$(mktemp -d "${TMPDIR:-/tmp}/probe.XXXXXXXX")
cd "$work"
export TMPDIR="$work/"
# Inject a controlled cancellation point in the PNG helper only, never in the store.
{
 sed -n '1,/^enum ScreenshotEditorFileIO/p' "$src/ScreenshotEditorFileIO.swift" | sed '/^@MainActor/,$d' | sed 's/func pngData()/func actualPNGData()/'
 sed -n '/^extension NSImage/,$p' "$src/ScreenshotEditorRenderer.swift"
} > Images.swift
swiftc -swift-version 6 -D SNAPX_ISOLATED_TESTS -parse-as-library "$src/HistoryDisk.swift" "$src/ScreenshotHistory.swift" Images.swift "$probe/HistoryProbe.swift" -o history
./history "$work"
swiftc -swift-version 6 -O -whole-module-optimization "$src/OpticalLoupeView.swift" "$src/AppPanelStyle.swift" "$probe/Stress.swift" -o loupe
./loupe 4096
swiftc -swift-version 6 -parse-as-library "$src/HistoryDisk.swift" "$probe/HistoryPeer.swift" -o peer
./peer A &
peer_pid=$!
./peer B
wait "$peer_pid"
