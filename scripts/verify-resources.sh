#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
ITERATIONS="${1:-1000}"
if ! [[ "$ITERATIONS" =~ ^[0-9]+$ ]] || [ "$ITERATIONS" -lt 100 ] || [ "$ITERATIONS" -gt 10000 ]; then
    printf 'Usage: %s [iterations-per-batch: 100..10000] [output-directory]\n' "$0" >&2
    exit 64
fi
mkdir -p "$PROJECT_DIR/.build"
RUN_DIR="${2:-$(mktemp -d "$PROJECT_DIR/.build/resource-stress.XXXXXX")}"
mkdir -p "$RUN_DIR"
RUN_DIR="$(cd "$RUN_DIR" && pwd)"
PROXY_PID=""
cleanup() {
    if [ -n "$PROXY_PID" ]; then
        kill "$PROXY_PID" 2>/dev/null || true
        wait "$PROXY_PID" 2>/dev/null || true
    fi
}
trap cleanup EXIT
python3 "$PROJECT_DIR/scripts/resource-stress-proxy.py" "$RUN_DIR/ports.json" > "$RUN_DIR/proxy.log" 2>&1 &
PROXY_PID=$!
for ((attempt=0; attempt<100; attempt++)); do
    if [ -s "$RUN_DIR/ports.json" ]; then break; fi
    if ! kill -0 "$PROXY_PID" 2>/dev/null; then cat "$RUN_DIR/proxy.log" >&2; exit 1; fi
    sleep 0.05
done
test -s "$RUN_DIR/ports.json"
SWIFT_TARGET="$(uname -m)-apple-macosx13.0"
swiftc -O -target "$SWIFT_TARGET" -enable-testing -emit-library -emit-module -module-name MoriCore \
    "$PROJECT_DIR"/Sources/MoriCore/*.swift \
    -emit-module-path "$RUN_DIR/MoriCore.swiftmodule" -o "$RUN_DIR/libMoriCore.dylib"
swiftc -O -target "$SWIFT_TARGET" -I "$RUN_DIR" -L "$RUN_DIR" -lMoriCore \
    -Xlinker -rpath -Xlinker "$RUN_DIR" \
    "$PROJECT_DIR/Sources/MoriApp/BrowserRenderProbe.swift" \
    "$PROJECT_DIR/Sources/MoriApp/MoriDialog.swift" \
    "$PROJECT_DIR/Sources/MoriApp/MoriTheme.swift" \
    "$PROJECT_DIR/Sources/MoriApp/MoriModel.swift" \
    "$PROJECT_DIR/scripts/check-resources.swift" \
    -o "$RUN_DIR/check-resources"
printf 'Resource stress output: %s\n' "$RUN_DIR"
"$RUN_DIR/check-resources" "$ITERATIONS" "$RUN_DIR/ports.json" "$RUN_DIR"
