#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$PROJECT_DIR/.build"
python3 "$PROJECT_DIR/scripts/check-release-transform.py"
CHECK_DIR="$(mktemp -d "$PROJECT_DIR/.build/mori-protection-check.XXXXXX")"
trap 'rm -rf "$CHECK_DIR"' EXIT
python3 "$PROJECT_DIR/scripts/prepare-release.py" "$PROJECT_DIR" "$CHECK_DIR"
swift test --disable-sandbox -c release --package-path "$CHECK_DIR" \
    --scratch-path "$PROJECT_DIR/.build/protection-tests"
