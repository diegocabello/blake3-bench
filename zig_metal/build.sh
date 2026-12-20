#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
OUT="/Users/diego/mystuff/Coding/blake3-bench/bin/blake3_zig_metal"

# 1. Compile Metal shader to precompiled metallib
xcrun -sdk macosx metal -O3 -std=metal3.2 -c "$DIR/blake3.metal" -o "$DIR/blake3.air"
xcrun -sdk macosx metallib "$DIR/blake3.air" -o "$DIR/blake3.metallib"

# 2. Compile Objective-C Metal bridge
clang -O3 -mcpu=native -fobjc-arc -c "$DIR/metal_bridge.m" -o "$DIR/metal_bridge.o"

# 3. Compile Zig driver (embedding blake3.metallib) and link with Metal + Foundation
zig build-exe \
    "$DIR/main.zig" \
    "$DIR/metal_bridge.o" \
    -O ReleaseFast \
    -lc \
    -lobjc \
    -framework Metal \
    -framework Foundation \
    -femit-bin="$OUT"

echo "Built $OUT"
