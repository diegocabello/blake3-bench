# BLAKE3 (64 MiB) Multi-Target Benchmark

Bit-exact BLAKE3 implementations across **FPGA RTL**, **Metal 4 GPU**, **10-core ARM NEON**, and **single-core scalar** targets on **Apple M4**, rendered as an animated bouncing-ball benchmark video ([`blake3_64mib_bench.mp4`](blake3_64mib_bench.mp4)).

Every runnable implementation hashes the exact same **64 MiB** buffer (`67,108,864` bytes, `buf[i] = i % 251`) and is verified to produce the exact BLAKE3 digest:

```
6837ea41ffe5fe2612df38ae49ca6e52341714f1a117d98ae400e4ac7885701d
```

## Results (64 MiB, Apple M4 + Versal V80 RTL)

| # | Implementation | Median Time | Throughput | Notes | Source |
|---|---|---:|---:|---|---|
| 1 | **FPGA** | **89.6 µs** | **748.9 GB/s** | AMD Versal V80 @ 400 MHz, 64 leaf cores + 4 `LOW_LATENCY=1` Merkle reducers, 92.2% sustained HBM2E (RTL model) | [`fpga/blake3_core.v`](fpga/blake3_core.v), [`fpga/model.py`](fpga/model.py) |
| 2 | **Zig + Metal** | **894 µs** | **75.1 GB/s** | Apple M4 GPU, Metal 4 (`MTL4CommandQueue`) + direct-load zero-barrier fused kernel (`TG=256`) + main P-core NEON overlap (`250` GPU + `6` CPU TGs) | [`zig_metal/blake3.metal`](zig_metal/blake3.metal), [`zig_metal/main.zig`](zig_metal/main.zig) |
| 3 | **C++ vectors** | **3.13 ms** | **21.4 GB/s** | 10-core Apple M4 NEON (4P + 6E dynamic subtree work-stealing, 2×4-way interleaved NEON) | [`cpp_simd/blake3_neon.cpp`](cpp_simd/blake3_neon.cpp) |
| 4 | **Mk SIMD** | **3.23 ms** | **20.8 GB/s** | 10-core Apple M4 NEON in Mk 0.13.3 (`std.simd` `Vec[u32, 8]` + dynamic subtree work-stealing) | [`mk_simd/blake3_simd.mk`](mk_simd/blake3_simd.mk) |
| 5 | **C** | **38.62 ms** | **1.74 GB/s** | 1-core scalar (0 NEON), 2-chunk half-round interleaved + 32-chunk 2-way parent batching | [`c/blake3.c`](c/blake3.c) |
| 6 | **Rust** | **39.31 ms** | **1.71 GB/s** | 1-core scalar (0 NEON), 2-chunk half-round interleaved + 32-chunk 2-way parent batching | [`rust/blake3.rs`](rust/blake3.rs) |
| 7 | **Zig** | **39.35 ms** | **1.71 GB/s** | 1-core scalar (0 NEON), 2-chunk half-round interleaved + 32-chunk 2-way parent batching | [`zig/blake3.zig`](zig/blake3.zig) |
| 8 | **Mk scalar** | **39.85 ms** | **1.68 GB/s** | 1-core scalar (0 NEON) in Mk 0.13.3, 2-chunk interleaved + 32-chunk 2-way parent batching | [`mk_scalar/blake3.mk`](mk_scalar/blake3.mk) |

## Build & Run (macOS Apple Silicon)

```sh
mkdir -p bin

# C (scalar, 0 NEON)
clang -O3 -mcpu=apple-m4 -fno-vectorize -fno-slp-vectorize -mllvm -enable-misched=false c/blake3.c -o bin/blake3_c

# Rust (scalar, 0 NEON)
rustc --edition 2021 -C opt-level=3 -C target-cpu=apple-m4 -C llvm-args=-vectorize-loops=false -C llvm-args=-vectorize-slp=false rust/blake3.rs -o bin/blake3_rust

# Zig (scalar, 0 NEON)
zig build-exe zig/blake3.zig -OReleaseFast -mcpu=apple_m4 -lc -femit-bin=bin/blake3_zig

# C++ vectors (10-core ARM NEON)
clang++ -O3 -std=c++17 -mcpu=native -fno-exceptions -fno-rtti -pthread cpp_simd/blake3_neon.cpp -o bin/blake3_cpp_simd

# Mk scalar & Mk SIMD (requires Mk-Lang 0.13.3+)
mk build -release -cpu apple-m4 -frame-pointers off -o bin/blake3_mk_scalar mk_scalar/blake3.mk
mk build -release -cpu apple-m4 -frame-pointers off -o bin/blake3_mk_simd mk_simd/blake3_simd.mk

# Zig + Metal (Metal 4 GPU)
./zig_metal/build.sh

# FPGA RTL functional verification + cycle/HBM2E model
python3 fpga/model.py
```

## Render the Bouncing-Ball Video

```sh
swiftc -O render/render.swift -o bin/render_video
./bin/render_video | ffmpeg -y -f rawvideo -pix_fmt rgba -s 1280x960 -r 60 -i - \
  -c:v libx264 -preset medium -crf 18 -pix_fmt yuv420p -movflags +faststart \
  blake3_64mib_bench.mp4
```
