#!/bin/bash
set -euo pipefail
# Never use an everyday account. The hosted runner is discarded after each job.
[[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted && "${RUNNER_OS:-}" == macOS ]] || {
  echo "Full tests require an isolated, disposable hosted macOS runner" >&2; exit 64;
}
export DEVELOPER_DIR="$(xcode-select -p)"
[[ -d "$DEVELOPER_DIR/Platforms/MacOSX.platform" ]]
[[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 26 ]]
[[ "$(xcrun --sdk macosx --show-sdk-version | cut -d. -f1)" -ge 26 ]]
xcodebuild -version
swift --version
python3 Scripts/check_boundaries.py
stage=$(mktemp -d "$RUNNER_TEMP/SnapX.XXXXXXXX")
export CFFIXED_USER_HOME="$stage/home" TMPDIR="$stage/tmp/"
sentinel="$CFFIXED_USER_HOME/Library/Application Support/SnapX/History"
mkdir -p "$TMPDIR" "$sentinel"
printf 'do-not-change' > "$sentinel/fixture"
export SNAPX_SNAPSHOT_OUT_DIR="$stage/snapshots" SNAPX_PREVIEW_OUTPUT_DIR="$stage/previews"
verify() { [[ "$(cat "$sentinel/fixture")" == do-not-change && "$(ls -A "$sentinel")" == fixture ]]; }
trap verify EXIT
bash Scripts/synthetic_checks.sh
swift test -Xswiftc -warnings-as-errors -Xswiftc -DSNAPX_ISOLATED_TESTS
verify
bash Tests/local_signing.sh
bash Tests/universal_build.sh
swift build -c release -Xswiftc -warnings-as-errors
