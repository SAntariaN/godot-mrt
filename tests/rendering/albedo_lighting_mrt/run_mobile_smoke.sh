#!/usr/bin/env bash
# Compiles and runs the Forward Mobile spatial shaders with a lit StandardMaterial3D
# and a custom light() material. The C++ build embeds GLSL without compiling it, so this
# runtime smoke test is what exercises scene_forward_mobile.glsl including the shared
# light include.
# Usage: tests/rendering/albedo_lighting_mrt/run_mobile_smoke.sh [godot-binary] [extra args...]

set -euo pipefail

GODOT="${1:-godot}"
shift || true
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
LOG_FILE="$(mktemp "${TMPDIR:-/tmp}/albedo_lighting_mrt_mobile_smoke.XXXXXX")"
trap 'rm -f "$LOG_FILE"' EXIT

set +e
"$GODOT" --path "$SCRIPT_DIR" --rendering-driver vulkan --rendering-method mobile --fixed-fps 60 "$@" res://mobile_smoke.tscn 2>&1 | tee "$LOG_FILE"
status=${PIPESTATUS[0]}
set -e

if [ "$status" -ne 0 ]; then
	exit "$status"
fi
if grep -Eq '^(ERROR|SCRIPT ERROR|SHADER ERROR):' "$LOG_FILE"; then
	echo "Unexpected engine error output detected; failing Mobile shader smoke test." >&2
	exit 1
fi
GODOT_CHECK_CI_LOG_ALL_ERRORS=1 python3 "$REPO_ROOT/misc/scripts/check_ci_log.py" "$LOG_FILE"
