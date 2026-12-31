#!/usr/bin/env bash
# Runs the Forward+ albedo/diffuse light MRT rendering test with a built editor binary.
# Usage:
#   tests/rendering/albedo_diffuse_light_mrt/run.sh [godot-binary] [extra godot args...]
# The rendering driver defaults to vulkan and can be overridden with:
#   tests/rendering/albedo_diffuse_light_mrt/run.sh /path/to/godot --rendering-driver d3d12
# On headless Linux use: xvfb-run -a tests/rendering/albedo_diffuse_light_mrt/run.sh /path/to/godot

set -euo pipefail

GODOT="${1:-godot}"
shift || true
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
LOG_FILE="$(mktemp "${TMPDIR:-/tmp}/albedo_diffuse_light_mrt_test.XXXXXX")"
FILTERED_LOG="$(mktemp "${TMPDIR:-/tmp}/albedo_diffuse_light_mrt_test_filtered.XXXXXX")"
trap 'rm -f "$LOG_FILE" "$FILTERED_LOG"' EXIT

set +e
"$GODOT" --path "$SCRIPT_DIR" --rendering-driver vulkan --rendering-method forward_plus --fixed-fps 60 "$@" res://test.tscn 2>&1 | tee "$LOG_FILE"
status=${PIPESTATUS[0]}
if [ "$status" -eq 0 ]; then
	"$GODOT" --path "$SCRIPT_DIR" --rendering-driver vulkan --rendering-method forward_plus --fixed-fps 60 "$@" res://test.tscn -- --surface-order=advanced-first 2>&1 | tee -a "$LOG_FILE"
	status=${PIPESTATUS[0]}
fi
if [ "$status" -eq 0 ]; then
	"$GODOT" --path "$SCRIPT_DIR" --rendering-driver vulkan --rendering-method forward_plus --fixed-fps 60 "$@" res://test.tscn -- --surface-order=surface-first 2>&1 | tee -a "$LOG_FILE"
	status=${PIPESTATUS[0]}
fi
set -e

if [ "$status" -ne 0 ]; then
	exit "$status"
fi
# test.gd intentionally triggers the one-time MSAA refusal error and asserts it
# was reported exactly once through the engine Logger.
grep -vF 'ERROR: Forward+ surface buffers are not supported with MSAA; rendering without them.' "$LOG_FILE" > "$FILTERED_LOG" || true
if grep -Eq '^(ERROR|SCRIPT ERROR|SHADER ERROR):' "$FILTERED_LOG"; then
	echo "Unexpected engine error output detected; failing albedo/diffuse light MRT test." >&2
	exit 1
fi
GODOT_CHECK_CI_LOG_ALL_ERRORS=1 python3 "$REPO_ROOT/misc/scripts/check_ci_log.py" "$FILTERED_LOG"
