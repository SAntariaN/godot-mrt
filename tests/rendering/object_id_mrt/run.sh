#!/usr/bin/env bash
# Runs the Forward+ render object ID rendering test with a built editor binary.
# Usage: tests/rendering/object_id_mrt/run.sh [godot-binary]

set -euo pipefail

GODOT="${1:-godot}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

exec "$GODOT" --path "$SCRIPT_DIR" --rendering-driver vulkan --fixed-fps 60 res://test.tscn
