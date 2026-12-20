const std = @import("std");

const CHUNK_LEN: usize = 1024;
const BLOCK_LEN: usize = 64;
const NUM_CHUNKS: usize = 65536;
const BUF_SIZE: usize = NUM_CHUNKS * CHUNK_LEN;

const CHUNK_START: u32 = 1 << 0;
const CHUNK_END: u32 = 1 << 1;
const PARENT: u32 = 1 << 2;
const ROOT: u32 = 1 << 3;

const IV = [8]u32{
    0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A,
    0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19,
};

inline fn g(a: *u32, b: *u32, c: *u32, d: *u32, mx: u32, my: u32) void {
    a.* = (a.* +% mx) +% b.*;
    d.* = std.math.rotr(u32, d.* ^ a.*, 16);
    c.* = c.* +% d.*;
    b.* = std.math.rotr(u32, b.* ^ c.*, 12);
    a.* = (a.* +% my) +% b.*;
    d.* = std.math.rotr(u32, d.* ^ a.*, 8);
    c.* = c.* +% d.*;
    b.* = std.math.rotr(u32, b.* ^ c.*, 7);
}

inline fn halfCol(
    v: *[16]u32,
    m: *const [16]u32,
    comptime k0: usize, comptime k1: usize, comptime k2: usize, comptime k3: usize,
    comptime k4: usize, comptime k5: usize, comptime k6: usize, comptime k7: usize,
) void {
    g(&v[0], &v[4], &v[8],  &v[12], m[k0], m[k1]);
    g(&v[1], &v[5], &v[9],  &v[13], m[k2], m[k3]);
    g(&v[2], &v[6], &v[10], &v[14], m[k4], m[k5]);
    g(&v[3], &v[7], &v[11], &v[15], m[k6], m[k7]);
}

inline fn halfDiag(
    v: *[16]u32,
    m: *const [16]u32,
    comptime k8: usize,  comptime k9: usize,  comptime k10: usize, comptime k11: usize,
    comptime k12: usize, comptime k13: usize, comptime k14: usize, comptime k15: usize,
) void {
    g(&v[0], &v[5], &v[10], &v[15], m[k8],  m[k9]);
    g(&v[1], &v[6], &v[11], &v[12], m[k10], m[k11]);
    g(&v[2], &v[7], &v[8],  &v[13], m[k12], m[k13]);
    g(&v[3], &v[4], &v[9],  &v[14], m[k14], m[k15]);
}

inline fn round2(
    a: *[16]u32, b: *[16]u32,
    ma: *const [16]u32, mb: *const [16]u32,
    comptime s: [16]usize,
) void {
    halfCol(a, ma, s[0], s[1], s[2], s[3], s[4], s[5], s[6], s[7]);
    halfCol(b, mb, s[0], s[1], s[2], s[3], s[4], s[5], s[6], s[7]);
    halfDiag(a, ma, s[8], s[9], s[10], s[11], s[12], s[13], s[14], s[15]);
    halfDiag(b, mb, s[8], s[9], s[10], s[11], s[12], s[13], s[14], s[15]);
    a[0] = asm ("" : [ret] "=r" (-> u32) : [a] "0" (a[0]), [b] "r" (b[0]));
    b[0] = asm ("" : [ret] "=r" (-> u32) : [b] "0" (b[0]), [a] "r" (a[0]));
}

const MSG_SCHEDULE = [7][16]usize{
    .{  0,  1,  2,  3,  4,  5,  6,  7,  8,  9, 10, 11, 12, 13, 14, 15 },
    .{  2,  6,  3, 10,  7,  0,  4, 13,  1, 11, 12,  5,  9, 14, 15,  8 },
    .{  3,  4, 10, 12, 13,  2,  7, 14,  6,  5,  9,  0, 11, 15,  8,  1 },
    .{ 10,  7, 12,  9, 14,  3, 13, 15,  4,  0, 11,  2,  5,  8,  1,  6 },
    .{ 12, 13,  9, 11, 15, 10, 14,  8,  7,  2,  5,  3,  0,  1,  6,  4 },
    .{  9, 14, 11,  5,  8, 12, 15,  1, 13,  3,  0, 10,  2,  6,  4,  7 },
    .{ 11, 15,  5,  0,  1,  9,  8,  6, 14, 10,  2, 12,  3,  4,  7, 13 },
};

inline fn compress2(
    cva: [8]u32, cvb: [8]u32,
    ma: *const [16]u32, mb: *const [16]u32,
    ct0: u64, ct1: u64, flags: u32,
) struct { [8]u32, [8]u32 } {
    var a = [16]u32{
        cva[0], cva[1], cva[2], cva[3], cva[4], cva[5], cva[6], cva[7],
        IV[0], IV[1], IV[2], IV[3], @truncate(ct0), @truncate(ct0 >> 32), BLOCK_LEN, flags,
    };
    var b = [16]u32{
        cvb[0], cvb[1], cvb[2], cvb[3], cvb[4], cvb[5], cvb[6], cvb[7],
        IV[0], IV[1], IV[2], IV[3], @truncate(ct1), @truncate(ct1 >> 32), BLOCK_LEN, flags,
    };
    inline for (MSG_SCHEDULE) |sched| {
        round2(&a, &b, ma, mb, sched);
    }
    return .{
        .{ a[0] ^ a[8], a[1] ^ a[9], a[2] ^ a[10], a[3] ^ a[11], a[4] ^ a[12], a[5] ^ a[13], a[6] ^ a[14], a[7] ^ a[15] },
        .{ b[0] ^ b[8], b[1] ^ b[9], b[2] ^ b[10], b[3] ^ b[11], b[4] ^ b[12], b[5] ^ b[13], b[6] ^ b[14], b[7] ^ b[15] },
    };
}

inline fn compress1(m: *const [16]u32, flags: u32) [8]u32 {
    var a = [16]u32{
        IV[0], IV[1], IV[2], IV[3], IV[4], IV[5], IV[6], IV[7],
        IV[0], IV[1], IV[2], IV[3], 0, 0, BLOCK_LEN, flags,
    };
    inline for (MSG_SCHEDULE) |s| {
        halfCol(&a, m, s[0], s[1], s[2], s[3], s[4], s[5], s[6], s[7]);
        halfDiag(&a, m, s[8], s[9], s[10], s[11], s[12], s[13], s[14], s[15]);
    }
    return .{
        a[0] ^ a[8], a[1] ^ a[9], a[2] ^ a[10], a[3] ^ a[11],
        a[4] ^ a[12], a[5] ^ a[13], a[6] ^ a[14], a[7] ^ a[15],
    };
}

inline fn joinCv(left: [8]u32, right: [8]u32) [16]u32 {
    return .{
        left[0], left[1], left[2], left[3], left[4], left[5], left[6], left[7],
        right[0], right[1], right[2], right[3], right[4], right[5], right[6], right[7],
    };
}

noinline fn hash2Chunks(chunk0: [*]align(4) const u8, chunk1: [*]align(4) const u8, idx0: u64) struct { [8]u32, [8]u32 } {
    var cv0 = IV;
    var cv1 = IV;
    for (0..16) |blk| {
        const flags: u32 = if (blk == 0) CHUNK_START else if (blk == 15) CHUNK_END else 0;
        const ma: *const [16]u32 = @ptrCast(@alignCast(chunk0 + blk * BLOCK_LEN));
        const mb: *const [16]u32 = @ptrCast(@alignCast(chunk1 + blk * BLOCK_LEN));
        const res = compress2(cv0, cv1, ma, mb, idx0, idx0 + 1, flags);
        cv0 = res[0];
        cv1 = res[1];
    }
    return .{ cv0, cv1 };
}

noinline fn compress2Parents(ma: *const [16]u32, mb: *const [16]u32) struct { [8]u32, [8]u32 } {
    return compress2(IV, IV, ma, mb, 0, 0, PARENT);
}

fn blake3HashBuf(buf: []const u8, cvs: [][8]u32) [32]u8 {
    _ = cvs;
    var stack: [17][8]u32 = undefined;
    var sp: usize = 0;
    var c: usize = 0;
    while (c < NUM_CHUNKS) : (c += 32) {
        var lv: [32][8]u32 = undefined;
        var i: usize = 0;
        while (i < 32) : (i += 2) {
            const r = hash2Chunks(@alignCast(buf.ptr + (c + i) * CHUNK_LEN), @alignCast(buf.ptr + (c + i + 1) * CHUNK_LEN), c + i);
            lv[i] = r[0];
            lv[i + 1] = r[1];
        }
        var nxt: [16][8]u32 = undefined;
        i = 0;
        while (i < 32) : (i += 4) {
            const pa = joinCv(lv[i], lv[i + 1]);
            const pb = joinCv(lv[i + 2], lv[i + 3]);
            const pr = compress2Parents(&pa, &pb);
            nxt[i >> 1] = pr[0];
            nxt[(i >> 1) + 1] = pr[1];
        }
        i = 0;
        while (i < 16) : (i += 4) {
            const pa = joinCv(nxt[i], nxt[i + 1]);
            const pb = joinCv(nxt[i + 2], nxt[i + 3]);
            const pr = compress2Parents(&pa, &pb);
            lv[i >> 1] = pr[0];
            lv[(i >> 1) + 1] = pr[1];
        }
        i = 0;
        while (i < 8) : (i += 4) {
            const pa = joinCv(lv[i], lv[i + 1]);
            const pb = joinCv(lv[i + 2], lv[i + 3]);
            const pr = compress2Parents(&pa, &pb);
            nxt[i >> 1] = pr[0];
            nxt[(i >> 1) + 1] = pr[1];
        }
        const pa = joinCv(nxt[0], nxt[1]);
        const pb = joinCv(nxt[2], nxt[3]);
        const pr = compress2Parents(&pa, &pb);

        var flags: u32 = if (c + 32 == NUM_CHUNKS and sp == 0) (PARENT | ROOT) else PARENT;
        const p16 = joinCv(pr[0], pr[1]);
        var cv = compress1(&p16, flags);

        var total: usize = (c + 32) >> 5;
        while ((total & 1) == 0) {
            sp -= 1;
            flags = if (c + 32 == NUM_CHUNKS and sp == 0) (PARENT | ROOT) else PARENT;
            const pnode = joinCv(stack[sp], cv);
            cv = compress1(&pnode, flags);
            total >>= 1;
        }
        stack[sp] = cv;
        sp += 1;
    }
    return @bitCast(stack[0]);
}

extern "c" fn clock_gettime(clk_id: c_int, tp: *Timespec) c_int;
const Timespec = extern struct { tv_sec: i64, tv_nsec: i64 };
const CLOCK_MONOTONIC: c_int = 6; // macOS CLOCK_MONOTONIC

fn nowMs() f64 {
    var ts: Timespec = undefined;
    _ = clock_gettime(CLOCK_MONOTONIC, &ts);
    return @as(f64, @floatFromInt(ts.tv_sec)) * 1000.0 + @as(f64, @floatFromInt(ts.tv_nsec)) / 1e6;
}

pub fn main() !void {
    const allocator = std.heap.page_allocator;
    const buf = try allocator.alloc(u8, BUF_SIZE);
    defer allocator.free(buf);
    for (buf, 0..) |*b, i| b.* = @intCast(i % 251);

    const cvs = try allocator.alloc([8]u32, NUM_CHUNKS);
    defer allocator.free(cvs);

    var out = blake3HashBuf(buf, cvs); // warmup

    var times: [7]f64 = undefined;
    for (&times) |*t| {
        const t0 = nowMs();
        out = blake3HashBuf(buf, cvs);
        t.* = nowMs() - t0;
    }
    std.mem.sort(f64, &times, {}, std.sort.asc(f64));

    var hex: [64]u8 = undefined;
    const alphabet = "0123456789abcdef";
    for (out, 0..) |b, i| {
        hex[i * 2] = alphabet[b >> 4];
        hex[i * 2 + 1] = alphabet[b & 0x0f];
    }
    std.debug.print("HASH: {s}\nTIME_MS: {d:.4}\n", .{ hex, times[3] });
}
