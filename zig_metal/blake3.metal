#include <metal_stdlib>
using namespace metal;

constant uint IV0 = 0x6A09E667u;
constant uint IV1 = 0xBB67AE85u;
constant uint IV2 = 0x3C6EF372u;
constant uint IV3 = 0xA54FF53Au;
constant uint IV4 = 0x510E527Fu;
constant uint IV5 = 0x9B05688Cu;
constant uint IV6 = 0x1F83D9ABu;
constant uint IV7 = 0x5BE0CD19u;

constant uint CHUNK_START = 1u << 0;
constant uint CHUNK_END   = 1u << 1;
constant uint PARENT      = 1u << 2;

// Interleaved 4-way G macro for maximum ILP on Apple M4 ALU pipelines
#define G_STEP1(a, b, c, d, mx) a = (a + (mx)) + b; d = rotate(d ^ a, 16u);
#define G_STEP2(a, b, c, d)     c = c + d;          b = rotate(b ^ c, 20u);
#define G_STEP3(a, b, c, d, my) a = (a + (my)) + b; d = rotate(d ^ a, 24u);
#define G_STEP4(a, b, c, d)     c = c + d;          b = rotate(b ^ c, 25u);

#define ROUND_ILP(m0, m1, m2, m3, m4, m5, m6, m7, m8, m9, m10, m11, m12, m13, m14, m15) \
    do { \
        G_STEP1(s0, s4, s8,  s12, m0);  G_STEP1(s1, s5, s9,  s13, m2);  G_STEP1(s2, s6, s10, s14, m4);  G_STEP1(s3, s7, s11, s15, m6);  \
        G_STEP2(s0, s4, s8,  s12);      G_STEP2(s1, s5, s9,  s13);      G_STEP2(s2, s6, s10, s14);      G_STEP2(s3, s7, s11, s15);      \
        G_STEP3(s0, s4, s8,  s12, m1);  G_STEP3(s1, s5, s9,  s13, m3);  G_STEP3(s2, s6, s10, s14, m5);  G_STEP3(s3, s7, s11, s15, m7);  \
        G_STEP4(s0, s4, s8,  s12);      G_STEP4(s1, s5, s9,  s13);      G_STEP4(s2, s6, s10, s14);      G_STEP4(s3, s7, s11, s15);      \
        G_STEP1(s0, s5, s10, s15, m8);  G_STEP1(s1, s6, s11, s12, m10); G_STEP1(s2, s7, s8,  s13, m12); G_STEP1(s3, s4, s9,  s14, m14); \
        G_STEP2(s0, s5, s10, s15);      G_STEP2(s1, s6, s11, s12);      G_STEP2(s2, s7, s8,  s13);      G_STEP2(s3, s4, s9,  s14);      \
        G_STEP3(s0, s5, s10, s15, m9);  G_STEP3(s1, s6, s11, s12, m11); G_STEP3(s2, s7, s8,  s13, m13); G_STEP3(s3, s4, s9,  s14, m15); \
        G_STEP4(s0, s5, s10, s15);      G_STEP4(s1, s6, s11, s12);      G_STEP4(s2, s7, s8,  s13);      G_STEP4(s3, s4, s9,  s14);      \
    } while (0)

static inline void compress_ilp(
    thread uint4 &cv0,
    thread uint4 &cv1,
    uint4 b0, uint4 b1, uint4 b2, uint4 b3,
    uint counter_lo, uint counter_hi,
    uint block_len, uint flags
) {
    uint s0  = cv0.x, s1  = cv0.y, s2  = cv0.z, s3  = cv0.w;
    uint s4  = cv1.x, s5  = cv1.y, s6  = cv1.z, s7  = cv1.w;
    uint s8  = IV0,   s9  = IV1,   s10 = IV2,   s11 = IV3;
    uint s12 = counter_lo, s13 = counter_hi, s14 = block_len, s15 = flags;

    uint m0  = b0.x, m1  = b0.y, m2  = b0.z, m3  = b0.w;
    uint m4  = b1.x, m5  = b1.y, m6  = b1.z, m7  = b1.w;
    uint m8  = b2.x, m9  = b2.y, m10 = b2.z, m11 = b2.w;
    uint m12 = b3.x, m13 = b3.y, m14 = b3.z, m15 = b3.w;

    ROUND_ILP(m0,  m1,  m2,  m3,  m4,  m5,  m6,  m7,  m8,  m9,  m10, m11, m12, m13, m14, m15);
    ROUND_ILP(m2,  m6,  m3,  m10, m7,  m0,  m4,  m13, m1,  m11, m12, m5,  m9,  m14, m15, m8);
    ROUND_ILP(m3,  m4,  m10, m12, m13, m2,  m7,  m14, m6,  m5,  m9,  m0,  m11, m15, m8,  m1);
    ROUND_ILP(m10, m7,  m12, m9,  m14, m3,  m13, m15, m4,  m0,  m11, m2,  m5,  m8,  m1,  m6);
    ROUND_ILP(m12, m13, m9,  m11, m15, m10, m14, m8,  m7,  m2,  m5,  m3,  m0,  m1,  m6,  m4);
    ROUND_ILP(m9,  m14, m11, m5,  m8,  m12, m15, m1,  m13, m3,  m0,  m10, m2,  m6,  m4,  m7);
    ROUND_ILP(m11, m15, m5,  m0,  m1,  m9,  m8,  m6,  m14, m10, m2,  m12, m3,  m4,  m7,  m13);

    cv0 = uint4(s0 ^ s8,  s1 ^ s9,  s2 ^ s10, s3 ^ s11);
    cv1 = uint4(s4 ^ s12, s5 ^ s13, s6 ^ s14, s7 ^ s15);
}

static inline void compress_parent_ilp(thread uint4 &cv0, thread uint4 &cv1, uint4 r0, uint4 r1) {
    uint4 l0 = cv0, l1 = cv1;
    cv0 = uint4(IV0, IV1, IV2, IV3);
    cv1 = uint4(IV4, IV5, IV6, IV7);
    compress_ilp(cv0, cv1, l0, l1, r0, r1, 0u, 0u, 64u, PARENT);
}

static inline void simd_reduce_32(thread uint4 &cv0, thread uint4 &cv1, uint lane) {
    for (uint delta = 1u; delta <= 16u; delta <<= 1u) {
        uint4 r0 = simd_shuffle_down(cv0, delta);
        uint4 r1 = simd_shuffle_down(cv1, delta);
        if ((lane & ((delta << 1u) - 1u)) == 0u) {
            compress_parent_ilp(cv0, cv1, r0, r1);
        }
    }
}

__attribute__((noinline))
static void tg_reduce_to_1(
    uint4 cv0, uint4 cv1,
    threadgroup uint4* tg_mem,
    uint tid, uint sgitg, uint num_sgs, uint lane, uint tgid,
    device uint4* out_cvs
) {
    uint nt = num_sgs * 32u;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    tg_mem[tid * 2u]      = cv0;
    tg_mem[tid * 2u + 1u] = cv1;
    threadgroup_barrier(mem_flags::mem_threadgroup);

    for (uint h = nt >> 1u; h >= 64u; h >>= 1u) {
        if (tid < h) {
            uint4 a0 = tg_mem[tid * 4u];
            uint4 a1 = tg_mem[tid * 4u + 1u];
            uint4 b0 = tg_mem[tid * 4u + 2u];
            uint4 b1 = tg_mem[tid * 4u + 3u];
            compress_parent_ilp(a0, a1, b0, b1);
            tg_mem[tid * 2u]      = a0;
            tg_mem[tid * 2u + 1u] = a1;
        }
        threadgroup_barrier(mem_flags::mem_threadgroup);
    }

    // 64 -> 32 -> 1 (1 simdgroup only; other simdgroups exit immediately)
    if (sgitg == 0u) {
        uint4 a0 = tg_mem[lane * 4u];
        uint4 a1 = tg_mem[lane * 4u + 1u];
        uint4 b0 = tg_mem[lane * 4u + 2u];
        uint4 b1 = tg_mem[lane * 4u + 3u];
        compress_parent_ilp(a0, a1, b0, b1);
        simd_reduce_32(a0, a1, lane);
        if (lane == 0u) {
            out_cvs[tgid * 2u]      = a0;
            out_cvs[tgid * 2u + 1u] = a1;
        }
    }
}

// Single-pass fused direct-load kernel: 1 chunk/thread, zero TG memory in chunk loop,
// 8 KiB TG memory for 256->1 reduction. Single compress_ilp copy for minimal I-cache & regs.
kernel void blake3_pass1_direct(
    const device uint4* input [[buffer(0)]],
    device uint4* out_cvs [[buffer(1)]],
    threadgroup uint4* tg_mem [[threadgroup(0)]],
    uint gid [[thread_position_in_grid]],
    uint tid [[thread_index_in_threadgroup]],
    uint tgid [[threadgroup_position_in_grid]],
    uint sgitg [[simdgroup_index_in_threadgroup]],
    uint num_sgs [[simdgroups_per_threadgroup]],
    uint lane [[thread_index_in_simdgroup]]
) {
    const device uint4* p = input + gid * 64u;
    uint4 cv0 = uint4(IV0, IV1, IV2, IV3);
    uint4 cv1 = uint4(IV4, IV5, IV6, IV7);

    for (uint blk = 0u; blk < 16u; ++blk) {
        const device uint4* b = p + blk * 4u;
        uint4 m0 = b[0], m1 = b[1], m2 = b[2], m3 = b[3];
        uint flags = (blk == 0u ? CHUNK_START : 0u) | (blk == 15u ? CHUNK_END : 0u);
        compress_ilp(cv0, cv1, m0, m1, m2, m3, gid, 0u, 64u, flags);
    }

    tg_reduce_to_1(cv0, cv1, tg_mem, tid, sgitg, num_sgs, lane, tgid, out_cvs);
}
