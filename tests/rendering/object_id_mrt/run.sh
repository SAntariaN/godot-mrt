#!/usr/bin/env bash
# Runs the Forward+ render object ID rendering test with a built editor binary.
# Usage:
#   tests/rendering/object_id_mrt/run.sh [godot-binary] [extra godot args...]
# The rendering driver defaults to vulkan and can be overridden with:
#   tests/rendering/object_id_mrt/run.sh /path/to/godot --rendering-driver d3d12
# On headless Linux use: xvfb-run -a tests/rendering/object_id_mrt/run.sh /path/to/godot

set -euo pipefail

GODOT="${1:-godot}"
shift || true
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

exec "$GODOT" --path "$SCRIPT_DIR" --rendering-driver vulkan --rendering-method forward_plus --fixed-fps 60 "$@" res://test.tscn
