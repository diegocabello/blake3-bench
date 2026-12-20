const std = @import("std");

const CHUNK_LEN: usize = 1024;
const NUM_CHUNKS: usize = 65536;
const BUF_SIZE: usize = NUM_CHUNKS * CHUNK_LEN;

const metallib_data = @embedFile("blake3.metallib");

const MetalCtx = opaque {};

extern "c" fn metal_init(metallib_bytes: [*]const u8, metallib_len: usize, input_size: usize) ?*MetalCtx;
extern "c" fn metal_input_ptr(ctx: *MetalCtx) [*]u8;
extern "c" fn metal_warmup(ctx: *MetalCtx, iters: u32) void;
extern "c" fn metal_hash_blake3(ctx: *MetalCtx, out_digest: *[32]u8) void;
extern "c" fn metal_destroy(ctx: *MetalCtx) void;

extern "c" fn clock_gettime(clk_id: c_int, tp: *Timespec) c_int;
extern "c" fn printf(fmt: [*:0]const u8, ...) c_int;

const Timespec = extern struct { tv_sec: i64, tv_nsec: i64 };
const CLOCK_MONOTONIC: c_int = 6; // macOS CLOCK_MONOTONIC

fn nowMs() f64 {
    var ts: Timespec = undefined;
    _ = clock_gettime(CLOCK_MONOTONIC, &ts);
    return @as(f64, @floatFromInt(ts.tv_sec)) * 1000.0 + @as(f64, @floatFromInt(ts.tv_nsec)) / 1e6;
}

pub fn main() !void {
    const ctx = metal_init(metallib_data.ptr, metallib_data.len, BUF_SIZE) orelse {
        return error.MetalInitFailed;
    };
    defer metal_destroy(ctx);

    const buf = metal_input_ptr(ctx)[0..BUF_SIZE];
    for (buf, 0..) |*b, i| {
        b.* = @intCast(i % 251);
    }

    var out: [32]u8 = undefined;
    metal_warmup(ctx, 80); // ramp Apple M4 GPU to boost P-state (~65ms)
    for (0..4) |_| {
        metal_hash_blake3(ctx, &out); // warm single-dispatch path
    }

    var times: [7]f64 = undefined;
    for (&times) |*t| {
        const t0 = nowMs();
        metal_hash_blake3(ctx, &out);
        t.* = nowMs() - t0;
    }
    std.mem.sort(f64, &times, {}, std.sort.asc(f64));

    var hex: [65]u8 = undefined;
    const alphabet = "0123456789abcdef";
    for (out, 0..) |b, i| {
        hex[i * 2] = alphabet[b >> 4];
        hex[i * 2 + 1] = alphabet[b & 0x0f];
    }
    hex[64] = 0;

    _ = printf("HASH: %s\nTIME_MS: %.4f\n", &hex, times[3]);
}
