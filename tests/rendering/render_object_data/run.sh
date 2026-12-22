#!/usr/bin/env bash
# Runs the Forward+ render object data rendering test with a built editor binary.
# Usage:
#   tests/rendering/render_object_data/run.sh [godot-binary] [extra godot args...]
# The rendering driver defaults to vulkan and can be overridden with:
#   tests/rendering/render_object_data/run.sh /path/to/godot --rendering-driver d3d12
# On headless Linux use: xvfb-run -a tests/rendering/render_object_data/run.sh /path/to/godot

set -euo pipefail

GODOT="${1:-godot}"
shift || true
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
LOG_FILE="$(mktemp "${TMPDIR:-/tmp}/render_object_data_test.XXXXXX.log")"
trap 'rm -f "$LOG_FILE"' EXIT

set +e
"$GODOT" --path "$SCRIPT_DIR" --rendering-driver vulkan --rendering-method forward_plus --fixed-fps 60 "$@" res://test.tscn 2>&1 | tee "$LOG_FILE"
status=${PIPESTATUS[0]}
set -e

if [ "$status" -ne 0 ]; then
	exit "$status"
fi
if grep -Eq '^(ERROR|SCRIPT ERROR|SHADER ERROR):' "$LOG_FILE"; then
	echo "Unexpected engine error output detected; failing render object data test." >&2
	exit 1
fi
