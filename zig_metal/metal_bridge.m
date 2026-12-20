#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#include <arm_neon.h>
#include <dispatch/dispatch.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "metal_bridge.h"

typedef uint64_t (*SignaledValueIMP)(id, SEL);

#define MTL4_SLOTS 2
#define MAX_CPU_WORKERS 9

typedef struct MetalCtx MetalCtx;

typedef struct {
    MetalCtx* ctx;
    uint32_t  worker_idx;
} WorkerArg;

struct MetalCtx {
    id<MTLDevice>               device;
    id<MTLCommandQueue>         queue;
    id<MTLComputePipelineState> pso_fused;
    id<MTLBuffer>               input_buf;
    id<MTLBuffer>               out_cvs_buf;
    id<MTLSharedEvent>          event;
    SignaledValueIMP            event_val_imp;
    SEL                         event_val_sel;
    uint64_t                    event_val;
    const uint32_t*             input_u32_ptr;
    uint32_t*                   out_cvs_ptr;
    uint32_t                    tg_size;
    uint32_t                    num_tgs;
    uint32_t                    gpu_tgs;
    uint32_t                    cpu_tgs;
    uint32_t                    cpu_threads;
    uint32_t                    tg_mem_bytes;
    int                         use_mtl4;
    int                         profile;
    // Optional persistent CPU workers (when cpu_threads > 1)
    pthread_t                   workers[MAX_CPU_WORKERS];
    WorkerArg                   worker_args[MAX_CPU_WORKERS];
    int                         workers_started;
    _Atomic uint32_t            job_gen;
    _Atomic uint32_t            next_cpu_tg;
    _Atomic uint32_t            workers_done;
    _Atomic uint32_t            workers_stop;
    // Metal 4 objects
    id<MTL4CommandQueue>        queue4;
    id<MTL4CommandAllocator>    alloc4[MTL4_SLOTS];
    id<MTL4CommandBuffer>       cmd4[MTL4_SLOTS];
    id<MTL4ArgumentTable>       arg_p1;
    id<MTLResidencySet>         res_set;
    uint32_t                    slot4;
};

static inline double uptime_ms_c(void) {
    return (double)clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6;
}

static inline uint32_t rotr32(uint32_t x, uint32_t n) {
    return (x >> n) | (x << (32u - n));
}

static void cpu_compress_parent(uint32_t out[8], const uint32_t left[8], const uint32_t right[8], uint32_t flags) {
    uint32_t m[16];
    memcpy(m, left, 32);
    memcpy(m + 8, right, 32);

    uint32_t s[16] = {
        0x6A09E667u, 0xBB67AE85u, 0x3C6EF372u, 0xA54FF53Au,
        0x510E527Fu, 0x9B05688Cu, 0x1F83D9ABu, 0x5BE0CD19u,
        0x6A09E667u, 0xBB67AE85u, 0x3C6EF372u, 0xA54FF53Au,
        0u, 0u, 64u, flags
    };

    #define CPU_G(a, b, c, d, mx, my) \
        s[a] = s[a] + s[b] + (mx); s[d] = rotr32(s[d] ^ s[a], 16u); \
        s[c] = s[c] + s[d];        s[b] = rotr32(s[b] ^ s[c], 12u); \
        s[a] = s[a] + s[b] + (my); s[d] = rotr32(s[d] ^ s[a], 8u);  \
        s[c] = s[c] + s[d];        s[b] = rotr32(s[b] ^ s[c], 7u);

    static const uint8_t sched[7][16] = {
        {0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15},
        {2, 6, 3, 10, 7, 0, 4, 13, 1, 11, 12, 5, 9, 14, 15, 8},
        {3, 4, 10, 12, 13, 2, 7, 14, 6, 5, 9, 0, 11, 15, 8, 1},
        {10, 7, 12, 9, 14, 3, 13, 15, 4, 0, 11, 2, 5, 8, 1, 6},
        {12, 13, 9, 11, 15, 10, 14, 8, 7, 2, 5, 3, 0, 1, 6, 4},
        {9, 14, 11, 5, 8, 12, 15, 1, 13, 3, 0, 10, 2, 6, 4, 7},
        {11, 15, 5, 0, 1, 9, 8, 6, 14, 10, 2, 12, 3, 4, 7, 13}
    };

    for (int r = 0; r < 7; ++r) {
        const uint8_t* p = sched[r];
        CPU_G(0, 4, 8,  12, m[p[0]],  m[p[1]]);
        CPU_G(1, 5, 9,  13, m[p[2]],  m[p[3]]);
        CPU_G(2, 6, 10, 14, m[p[4]],  m[p[5]]);
        CPU_G(3, 7, 11, 15, m[p[6]],  m[p[7]]);
        CPU_G(0, 5, 10, 15, m[p[8]],  m[p[9]]);
        CPU_G(1, 6, 11, 12, m[p[10]], m[p[11]]);
        CPU_G(2, 7, 8,  13, m[p[12]], m[p[13]]);
        CPU_G(3, 4, 9,  14, m[p[14]], m[p[15]]);
    }
    #undef CPU_G

    for (int i = 0; i < 8; ++i) {
        out[i] = s[i] ^ s[i + 8];
    }
}

static inline uint32x4_t neon_rotr16(uint32x4_t x) {
    return vreinterpretq_u32_u16(vrev32q_u16(vreinterpretq_u16_u32(x)));
}

static inline uint32x4_t neon_rotr12(uint32x4_t x) {
    return vsliq_n_u32(vshrq_n_u32(x, 12), x, 20);
}

static inline uint32x4_t neon_rotr8(uint32x4_t x) {
    static const uint8_t idx[16] = {
        1, 2, 3, 0,  5, 6, 7, 4,  9, 10, 11, 8,  13, 14, 15, 12
    };
    return vreinterpretq_u32_u8(vqtbl1q_u8(vreinterpretq_u8_u32(x), vld1q_u8(idx)));
}

static inline uint32x4_t neon_rotr7(uint32x4_t x) {
    return vsliq_n_u32(vshrq_n_u32(x, 7), x, 25);
}

static inline void transpose4x4(
    uint32x4_t r0, uint32x4_t r1, uint32x4_t r2, uint32x4_t r3,
    uint32x4_t* o0, uint32x4_t* o1, uint32x4_t* o2, uint32x4_t* o3
) {
    uint32x4_t t0 = vtrn1q_u32(r0, r1);
    uint32x4_t t1 = vtrn2q_u32(r0, r1);
    uint32x4_t t2 = vtrn1q_u32(r2, r3);
    uint32x4_t t3 = vtrn2q_u32(r2, r3);
    *o0 = vreinterpretq_u32_u64(vtrn1q_u64(vreinterpretq_u64_u32(t0), vreinterpretq_u64_u32(t2)));
    *o1 = vreinterpretq_u32_u64(vtrn1q_u64(vreinterpretq_u64_u32(t1), vreinterpretq_u64_u32(t3)));
    *o2 = vreinterpretq_u32_u64(vtrn2q_u64(vreinterpretq_u64_u32(t0), vreinterpretq_u64_u32(t2)));
    *o3 = vreinterpretq_u32_u64(vtrn2q_u64(vreinterpretq_u64_u32(t1), vreinterpretq_u64_u32(t3)));
}

static inline void neon_compress_parent_4x(uint32_t* out, const uint32_t* in) {
    // Load 4 parent blocks (each 16 uint32_t = left CV + right CV) and transpose to 16 x uint32x4_t
    uint32x4_t m0, m1, m2, m3, m4, m5, m6, m7, m8, m9, m10, m11, m12, m13, m14, m15;
    transpose4x4(vld1q_u32(in + 0),  vld1q_u32(in + 16), vld1q_u32(in + 32), vld1q_u32(in + 48), &m0,  &m1,  &m2,  &m3);
    transpose4x4(vld1q_u32(in + 4),  vld1q_u32(in + 20), vld1q_u32(in + 36), vld1q_u32(in + 52), &m4,  &m5,  &m6,  &m7);
    transpose4x4(vld1q_u32(in + 8),  vld1q_u32(in + 24), vld1q_u32(in + 40), vld1q_u32(in + 56), &m8,  &m9,  &m10, &m11);
    transpose4x4(vld1q_u32(in + 12), vld1q_u32(in + 28), vld1q_u32(in + 44), vld1q_u32(in + 60), &m12, &m13, &m14, &m15);

    uint32x4_t s0  = vdupq_n_u32(0x6A09E667u);
    uint32x4_t s1  = vdupq_n_u32(0xBB67AE85u);
    uint32x4_t s2  = vdupq_n_u32(0x3C6EF372u);
    uint32x4_t s3  = vdupq_n_u32(0xA54FF53Au);
    uint32x4_t s4  = vdupq_n_u32(0x510E527Fu);
    uint32x4_t s5  = vdupq_n_u32(0x9B05688Cu);
    uint32x4_t s6  = vdupq_n_u32(0x1F83D9ABu);
    uint32x4_t s7  = vdupq_n_u32(0x5BE0CD19u);
    uint32x4_t s8  = s0;
    uint32x4_t s9  = s1;
    uint32x4_t s10 = s2;
    uint32x4_t s11 = s3;
    uint32x4_t s12 = vdupq_n_u32(0u);
    uint32x4_t s13 = vdupq_n_u32(0u);
    uint32x4_t s14 = vdupq_n_u32(64u);
    uint32x4_t s15 = vdupq_n_u32(4u); // PARENT

    #define NG(a, b, c, d, mx, my) \
        a = vaddq_u32(vaddq_u32(a, b), mx); d = neon_rotr16(veorq_u32(d, a)); \
        c = vaddq_u32(c, d);                b = neon_rotr12(veorq_u32(b, c)); \
        a = vaddq_u32(vaddq_u32(a, b), my); d = neon_rotr8(veorq_u32(d, a));  \
        c = vaddq_u32(c, d);                b = neon_rotr7(veorq_u32(b, c));

    #define NROUND(x0,x1,x2,x3,x4,x5,x6,x7,x8,x9,x10,x11,x12,x13,x14,x15) \
        NG(s0, s4, s8,  s12, x0,  x1);  NG(s1, s5, s9,  s13, x2,  x3);  \
        NG(s2, s6, s10, s14, x4,  x5);  NG(s3, s7, s11, s15, x6,  x7);  \
        NG(s0, s5, s10, s15, x8,  x9);  NG(s1, s6, s11, s12, x10, x11); \
        NG(s2, s7, s8,  s13, x12, x13); NG(s3, s4, s9,  s14, x14, x15);

    NROUND(m0,  m1,  m2,  m3,  m4,  m5,  m6,  m7,  m8,  m9,  m10, m11, m12, m13, m14, m15);
    NROUND(m2,  m6,  m3,  m10, m7,  m0,  m4,  m13, m1,  m11, m12, m5,  m9,  m14, m15, m8);
    NROUND(m3,  m4,  m10, m12, m13, m2,  m7,  m14, m6,  m5,  m9,  m0,  m11, m15, m8,  m1);
    NROUND(m10, m7,  m12, m9,  m14, m3,  m13, m15, m4,  m0,  m11, m2,  m5,  m8,  m1,  m6);
    NROUND(m12, m13, m9,  m11, m15, m10, m14, m8,  m7,  m2,  m5,  m3,  m0,  m1,  m6,  m4);
    NROUND(m9,  m14, m11, m5,  m8,  m12, m15, m1,  m13, m3,  m0,  m10, m2,  m6,  m4,  m7);
    NROUND(m11, m15, m5,  m0,  m1,  m9,  m8,  m6,  m14, m10, m2,  m12, m3,  m4,  m7,  m13);

    #undef NROUND
    #undef NG

    uint32x4_t v0 = veorq_u32(s0, s8),  v1 = veorq_u32(s1, s9);
    uint32x4_t v2 = veorq_u32(s2, s10), v3 = veorq_u32(s3, s11);
    uint32x4_t v4 = veorq_u32(s4, s12), v5 = veorq_u32(s5, s13);
    uint32x4_t v6 = veorq_u32(s6, s14), v7 = veorq_u32(s7, s15);

    uint32x4_t o0, o1, o2, o3;
    transpose4x4(v0, v1, v2, v3, &o0, &o1, &o2, &o3);
    vst1q_u32(out + 0,  o0);
    vst1q_u32(out + 8,  o1);
    vst1q_u32(out + 16, o2);
    vst1q_u32(out + 24, o3);

    transpose4x4(v4, v5, v6, v7, &o0, &o1, &o2, &o3);
    vst1q_u32(out + 4,  o0);
    vst1q_u32(out + 12, o1);
    vst1q_u32(out + 20, o2);
    vst1q_u32(out + 28, o3);
}

static void cpu_reduce_to_root(const uint32_t* cvs, size_t n, uint8_t out_digest[32]) {
    uint32_t tmp[512 * 8];
    const uint32_t* src = cvs;
    while (n >= 8) {
        size_t half = n >> 1;
        for (size_t i = 0; i < half; i += 4) {
            neon_compress_parent_4x(tmp + i * 8, src + i * 16);
        }
        src = tmp;
        n = half;
    }
    if (n == 4) {
        cpu_compress_parent(tmp,     src,      src + 8,  4u);
        cpu_compress_parent(tmp + 8, src + 16, src + 24, 4u);
        src = tmp;
    }
    uint32_t root[8];
    cpu_compress_parent(root, src, src + 8, 4u | 8u);
    memcpy(out_digest, root, 32);
}

static inline void neon_hash_chunks_4x(uint32_t* out_cvs, const uint32_t* in, uint32_t base_chunk) {
    uint32x4_t cv[8] = {
        vdupq_n_u32(0x6A09E667u), vdupq_n_u32(0xBB67AE85u),
        vdupq_n_u32(0x3C6EF372u), vdupq_n_u32(0xA54FF53Au),
        vdupq_n_u32(0x510E527Fu), vdupq_n_u32(0x9B05688Cu),
        vdupq_n_u32(0x1F83D9ABu), vdupq_n_u32(0x5BE0CD19u),
    };
    const uint32_t ctr_arr[4] = { base_chunk, base_chunk + 1u, base_chunk + 2u, base_chunk + 3u };

    #define NG1(a, b, c, d, mx) a = vaddq_u32(vaddq_u32(a, b), mx); d = neon_rotr16(veorq_u32(d, a));
    #define NG2(a, b, c, d)     c = vaddq_u32(c, d);                b = neon_rotr12(veorq_u32(b, c));
    #define NG3(a, b, c, d, my) a = vaddq_u32(vaddq_u32(a, b), my); d = neon_rotr8(veorq_u32(d, a));
    #define NG4(a, b, c, d)     c = vaddq_u32(c, d);                b = neon_rotr7(veorq_u32(b, c));

    #define NROUND(x0,x1,x2,x3,x4,x5,x6,x7,x8,x9,x10,x11,x12,x13,x14,x15) \
        NG1(s0, s4, s8,  s12, x0);  NG1(s1, s5, s9,  s13, x2);  NG1(s2, s6, s10, s14, x4);  NG1(s3, s7, s11, s15, x6);  \
        NG2(s0, s4, s8,  s12);      NG2(s1, s5, s9,  s13);      NG2(s2, s6, s10, s14);      NG2(s3, s7, s11, s15);      \
        NG3(s0, s4, s8,  s12, x1);  NG3(s1, s5, s9,  s13, x3);  NG3(s2, s6, s10, s14, x5);  NG3(s3, s7, s11, s15, x7);  \
        NG4(s0, s4, s8,  s12);      NG4(s1, s5, s9,  s13);      NG4(s2, s6, s10, s14);      NG4(s3, s7, s11, s15);      \
        NG1(s0, s5, s10, s15, x8);  NG1(s1, s6, s11, s12, x10); NG1(s2, s7, s8,  s13, x12); NG1(s3, s4, s9,  s14, x14); \
        NG2(s0, s5, s10, s15);      NG2(s1, s6, s11, s12);      NG2(s2, s7, s8,  s13);      NG2(s3, s4, s9,  s14);      \
        NG3(s0, s5, s10, s15, x9);  NG3(s1, s6, s11, s12, x11); NG3(s2, s7, s8,  s13, x13); NG3(s3, s4, s9,  s14, x15); \
        NG4(s0, s5, s10, s15);      NG4(s1, s6, s11, s12);      NG4(s2, s7, s8,  s13);      NG4(s3, s4, s9,  s14);

    for (uint32_t blk = 0; blk < 16u; ++blk) {
        const uint32_t* p = in + blk * 16u;
        uint32x4_t m0, m1, m2, m3, m4, m5, m6, m7, m8, m9, m10, m11, m12, m13, m14, m15;
        transpose4x4(vld1q_u32(p + 0),  vld1q_u32(p + 256), vld1q_u32(p + 512), vld1q_u32(p + 768), &m0,  &m1,  &m2,  &m3);
        transpose4x4(vld1q_u32(p + 4),  vld1q_u32(p + 260), vld1q_u32(p + 516), vld1q_u32(p + 772), &m4,  &m5,  &m6,  &m7);
        transpose4x4(vld1q_u32(p + 8),  vld1q_u32(p + 264), vld1q_u32(p + 520), vld1q_u32(p + 776), &m8,  &m9,  &m10, &m11);
        transpose4x4(vld1q_u32(p + 12), vld1q_u32(p + 268), vld1q_u32(p + 524), vld1q_u32(p + 780), &m12, &m13, &m14, &m15);

        uint32x4_t s0  = cv[0], s1  = cv[1], s2  = cv[2], s3  = cv[3];
        uint32x4_t s4  = cv[4], s5  = cv[5], s6  = cv[6], s7  = cv[7];
        uint32x4_t s8  = vdupq_n_u32(0x6A09E667u);
        uint32x4_t s9  = vdupq_n_u32(0xBB67AE85u);
        uint32x4_t s10 = vdupq_n_u32(0x3C6EF372u);
        uint32x4_t s11 = vdupq_n_u32(0xA54FF53Au);
        uint32x4_t s12 = vld1q_u32(ctr_arr);
        uint32x4_t s13 = vdupq_n_u32(0u);
        uint32x4_t s14 = vdupq_n_u32(64u);
        uint32x4_t s15 = vdupq_n_u32((blk == 0u ? 1u : 0u) | (blk == 15u ? 2u : 0u));

        NROUND(m0,  m1,  m2,  m3,  m4,  m5,  m6,  m7,  m8,  m9,  m10, m11, m12, m13, m14, m15);
        NROUND(m2,  m6,  m3,  m10, m7,  m0,  m4,  m13, m1,  m11, m12, m5,  m9,  m14, m15, m8);
        NROUND(m3,  m4,  m10, m12, m13, m2,  m7,  m14, m6,  m5,  m9,  m0,  m11, m15, m8,  m1);
        NROUND(m10, m7,  m12, m9,  m14, m3,  m13, m15, m4,  m0,  m11, m2,  m5,  m8,  m1,  m6);
        NROUND(m12, m13, m9,  m11, m15, m10, m14, m8,  m7,  m2,  m5,  m3,  m0,  m1,  m6,  m4);
        NROUND(m9,  m14, m11, m5,  m8,  m12, m15, m1,  m13, m3,  m0,  m10, m2,  m6,  m4,  m7);
        NROUND(m11, m15, m5,  m0,  m1,  m9,  m8,  m6,  m14, m10, m2,  m12, m3,  m4,  m7,  m13);

        cv[0] = veorq_u32(s0, s8);  cv[1] = veorq_u32(s1, s9);
        cv[2] = veorq_u32(s2, s10); cv[3] = veorq_u32(s3, s11);
        cv[4] = veorq_u32(s4, s12); cv[5] = veorq_u32(s5, s13);
        cv[6] = veorq_u32(s6, s14); cv[7] = veorq_u32(s7, s15);
    }

    #undef NROUND
    #undef NG4
    #undef NG3
    #undef NG2
    #undef NG1

    uint32x4_t o0, o1, o2, o3;
    transpose4x4(cv[0], cv[1], cv[2], cv[3], &o0, &o1, &o2, &o3);
    vst1q_u32(out_cvs + 0,  o0);
    vst1q_u32(out_cvs + 8,  o1);
    vst1q_u32(out_cvs + 16, o2);
    vst1q_u32(out_cvs + 24, o3);

    transpose4x4(cv[4], cv[5], cv[6], cv[7], &o0, &o1, &o2, &o3);
    vst1q_u32(out_cvs + 4,  o0);
    vst1q_u32(out_cvs + 12, o1);
    vst1q_u32(out_cvs + 20, o2);
    vst1q_u32(out_cvs + 28, o3);
}

static void cpu_hash_tail_range(
    const uint32_t* input_u32,
    uint32_t* out_cvs,
    uint32_t start_tg,
    uint32_t count_tgs,
    uint32_t chunks_per_tg
) {
    uint32_t tmp[512 * 8];
    for (uint32_t t = 0; t < count_tgs; ++t) {
        uint32_t tg_idx = start_tg + t;
        uint32_t base_chunk = tg_idx * chunks_per_tg;
        for (uint32_t c = 0; c < chunks_per_tg; c += 4u) {
            neon_hash_chunks_4x(tmp + c * 8u, input_u32 + (size_t)(base_chunk + c) * 256u, base_chunk + c);
        }
        size_t n = chunks_per_tg;
        while (n >= 8) {
            size_t half = n >> 1;
            for (size_t i = 0; i < half; i += 4) {
                neon_compress_parent_4x(tmp + i * 8, tmp + i * 16);
            }
            n = half;
        }
        if (n == 4) {
            cpu_compress_parent(tmp,     tmp,      tmp + 8,  4u);
            cpu_compress_parent(tmp + 8, tmp + 16, tmp + 24, 4u);
        }
        cpu_compress_parent(out_cvs + tg_idx * 8u, tmp, tmp + 8, 4u);
    }
}

static void* cpu_worker_loop(void* arg) {
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
    WorkerArg* wa = (WorkerArg*)arg;
    MetalCtx* ctx = wa->ctx;
    uint32_t chunks_per_tg = 65536u / ctx->num_tgs;
    uint32_t cpu_tgs = ctx->cpu_tgs;
    uint32_t gpu_tgs = ctx->gpu_tgs;

    uint32_t seen_gen = 0;
    for (;;) {
        uint32_t g;
        while ((g = atomic_load_explicit(&ctx->job_gen, memory_order_acquire)) == seen_gen) {
            if (atomic_load_explicit(&ctx->workers_stop, memory_order_relaxed)) {
                return NULL;
            }
            __builtin_arm_yield();
        }
        seen_gen = g;
        for (;;) {
            uint32_t t = atomic_fetch_add_explicit(&ctx->next_cpu_tg, 1u, memory_order_relaxed);
            if (t >= cpu_tgs) break;
            cpu_hash_tail_range(ctx->input_u32_ptr, ctx->out_cvs_ptr, gpu_tgs + t, 1u, chunks_per_tg);
        }
        atomic_fetch_add_explicit(&ctx->workers_done, 1u, memory_order_release);
    }
}

static void start_cpu_workers(MetalCtx* ctx) {
    if (ctx->workers_started || ctx->cpu_tgs == 0 || ctx->cpu_threads <= 1u) return;
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
    atomic_store_explicit(&ctx->job_gen, 0u, memory_order_relaxed);
    atomic_store_explicit(&ctx->next_cpu_tg, 0u, memory_order_relaxed);
    atomic_store_explicit(&ctx->workers_done, 0u, memory_order_relaxed);
    atomic_store_explicit(&ctx->workers_stop, 0u, memory_order_relaxed);
    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_set_qos_class_np(&attr, QOS_CLASS_USER_INTERACTIVE, 0);
    for (uint32_t w = 0; w < ctx->cpu_threads - 1u; ++w) {
        ctx->worker_args[w].ctx = ctx;
        ctx->worker_args[w].worker_idx = w + 1u;
        pthread_create(&ctx->workers[w], &attr, cpu_worker_loop, &ctx->worker_args[w]);
    }
    pthread_attr_destroy(&attr);
    ctx->workers_started = 1;
}

static inline void cpu_run_tail_parallel(MetalCtx* ctx) {
    if (ctx->cpu_tgs == 0) return;
    uint32_t nthreads = ctx->cpu_threads;
    uint32_t chunks_per_tg = 65536u / ctx->num_tgs;
    if (nthreads <= 1u) {
        cpu_hash_tail_range(ctx->input_u32_ptr, ctx->out_cvs_ptr, ctx->gpu_tgs, ctx->cpu_tgs, chunks_per_tg);
        return;
    }
    if (!ctx->workers_started) start_cpu_workers(ctx);
    uint32_t nworkers = nthreads - 1u;
    uint32_t cpu_tgs = ctx->cpu_tgs;
    uint32_t gpu_tgs = ctx->gpu_tgs;
    atomic_store_explicit(&ctx->next_cpu_tg, 0u, memory_order_relaxed);
    atomic_store_explicit(&ctx->workers_done, 0u, memory_order_relaxed);
    atomic_fetch_add_explicit(&ctx->job_gen, 1u, memory_order_release);

    for (;;) {
        uint32_t t = atomic_fetch_add_explicit(&ctx->next_cpu_tg, 1u, memory_order_relaxed);
        if (t >= cpu_tgs) break;
        cpu_hash_tail_range(ctx->input_u32_ptr, ctx->out_cvs_ptr, gpu_tgs + t, 1u, chunks_per_tg);
    }
    while (atomic_load_explicit(&ctx->workers_done, memory_order_acquire) < nworkers) {
        __builtin_arm_yield();
    }
}

MetalCtx* metal_init(const void* metallib_bytes, size_t metallib_len, size_t input_size) {
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
    @autoreleasepool {
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        if (!device) {
            fprintf(stderr, "Metal: failed to get default device\n");
            return NULL;
        }

        dispatch_data_t data = dispatch_data_create(
            metallib_bytes, metallib_len, NULL, DISPATCH_DATA_DESTRUCTOR_DEFAULT
        );
        NSError* err = nil;
        id<MTLLibrary> lib = [device newLibraryWithData:data error:&err];
        if (!lib) {
            fprintf(stderr, "Metal: newLibraryWithData failed: %s\n",
                    err ? [[err localizedDescription] UTF8String] : "unknown");
            return NULL;
        }

        int use_mtl4 = getenv("BLAKE3_MTL4") ? atoi(getenv("BLAKE3_MTL4")) : 1;
        uint32_t tg_size = 256;
        const char* tg_env = getenv("BLAKE3_TG");
        if (tg_env) {
            int v = atoi(tg_env);
            if (v == 64 || v == 128 || v == 256 || v == 512) tg_size = (uint32_t)v;
        }
        uint32_t num_tgs = 65536u / tg_size;
        const char* cpu_env = getenv("BLAKE3_CPU_TGS");
        uint32_t cpu_tgs = cpu_env ? (uint32_t)atoi(cpu_env) : 6u;
        if (cpu_tgs >= num_tgs) cpu_tgs = 0;
        const char* thr_env = getenv("BLAKE3_CPU_THREADS");
        uint32_t cpu_threads = thr_env ? (uint32_t)atoi(thr_env) : 1u;
        if (cpu_threads < 1u) cpu_threads = 1u;
        if (cpu_threads > MAX_CPU_WORKERS + 1u) cpu_threads = MAX_CPU_WORKERS + 1u;
        uint32_t gpu_tgs = num_tgs - cpu_tgs;
        uint32_t tg_mem_bytes = tg_size * 32u;

        id<MTLFunction> fn_fused = [lib newFunctionWithName:@"blake3_pass1_direct"];
        if (!fn_fused) {
            fprintf(stderr, "Metal: failed to find kernel function\n");
            return NULL;
        }

        MTLComputePipelineDescriptor* df = [[MTLComputePipelineDescriptor alloc] init];
        df.computeFunction = fn_fused;
        df.threadGroupSizeIsMultipleOfThreadExecutionWidth = YES;
        df.maxTotalThreadsPerThreadgroup = tg_size;
        id<MTLComputePipelineState> pso_fused = [device newComputePipelineStateWithDescriptor:df options:MTLPipelineOptionNone reflection:nil error:&err];
        if (!pso_fused) {
            fprintf(stderr, "Metal: PSO creation failed: %s\n",
                    err ? [[err localizedDescription] UTF8String] : "unknown");
            return NULL;
        }

        id<MTLCommandQueue> queue = [device newCommandQueue];
        if (!queue) {
            fprintf(stderr, "Metal: failed to create command queue\n");
            return NULL;
        }

        MTLResourceOptions shared_opts = MTLResourceStorageModeShared | MTLResourceHazardTrackingModeUntracked;
        id<MTLBuffer> input_buf   = [device newBufferWithLength:input_size     options:shared_opts];
        id<MTLBuffer> out_cvs_buf = [device newBufferWithLength:(num_tgs * 32) options:shared_opts];
        if (!input_buf || !out_cvs_buf) {
            fprintf(stderr, "Metal: resource allocation failed\n");
            return NULL;
        }

        id<MTLSharedEvent> event = [device newSharedEvent];
        if (!event) {
            fprintf(stderr, "Metal: shared event creation failed\n");
            return NULL;
        }

        SEL ev_sel = @selector(signaledValue);
        SignaledValueIMP ev_imp = (SignaledValueIMP)class_getMethodImplementation(object_getClass(event), ev_sel);

        MetalCtx* ctx = (MetalCtx*)calloc(1, sizeof(MetalCtx));
        ctx->device        = device;
        ctx->queue         = queue;
        ctx->pso_fused     = pso_fused;
        ctx->input_buf     = input_buf;
        ctx->out_cvs_buf   = out_cvs_buf;
        ctx->event         = event;
        ctx->event_val_imp = ev_imp;
        ctx->event_val_sel = ev_sel;
        ctx->event_val     = 0;
        ctx->input_u32_ptr = (const uint32_t*)[input_buf contents];
        ctx->out_cvs_ptr   = (uint32_t*)[out_cvs_buf contents];
        ctx->tg_size       = tg_size;
        ctx->num_tgs       = num_tgs;
        ctx->gpu_tgs       = gpu_tgs;
        ctx->cpu_tgs       = cpu_tgs;
        ctx->cpu_threads   = cpu_threads;
        ctx->tg_mem_bytes  = tg_mem_bytes;
        ctx->use_mtl4      = use_mtl4;
        ctx->profile       = getenv("BLAKE3_PROFILE") != NULL ? 1 : 0;

        if (use_mtl4) {
            ctx->queue4 = [device newMTL4CommandQueue];
            for (int i = 0; i < MTL4_SLOTS; ++i) {
                ctx->alloc4[i] = [device newCommandAllocator];
                ctx->cmd4[i]   = [device newCommandBuffer];
            }
            ctx->slot4 = 0;

            MTLResidencySetDescriptor* rsDesc = [[MTLResidencySetDescriptor alloc] init];
            rsDesc.initialCapacity = 4;
            ctx->res_set = [device newResidencySetWithDescriptor:rsDesc error:&err];
            [ctx->res_set addAllocation:input_buf];
            [ctx->res_set addAllocation:out_cvs_buf];
            [ctx->res_set commit];
            [ctx->queue4 addResidencySet:ctx->res_set];

            MTL4ArgumentTableDescriptor* atDesc = [[MTL4ArgumentTableDescriptor alloc] init];
            atDesc.maxBufferBindCount = 2;
            ctx->arg_p1 = [device newArgumentTableWithDescriptor:atDesc error:&err];
            [ctx->arg_p1 setAddress:[input_buf gpuAddress] atIndex:0];
            [ctx->arg_p1 setAddress:[out_cvs_buf gpuAddress] atIndex:1];
        }

        if (ctx->profile) {
            fprintf(stderr, "MTL4=%d TG=%u gpu_tgs=%u cpu_tgs=%u thr=%u tg_mem=%u\n",
                    use_mtl4, tg_size, gpu_tgs, cpu_tgs, cpu_threads, tg_mem_bytes);
        }
        return ctx;
    }
}

uint8_t* metal_input_ptr(MetalCtx* ctx) {
    return (uint8_t*)[ctx->input_buf contents];
}

static inline void encode_blake3_passes(MetalCtx* ctx, id<MTLComputeCommandEncoder> enc) {
    [enc setComputePipelineState:ctx->pso_fused];
    [enc setBuffer:ctx->input_buf offset:0 atIndex:0];
    [enc setBuffer:ctx->out_cvs_buf offset:0 atIndex:1];
    [enc setThreadgroupMemoryLength:ctx->tg_mem_bytes atIndex:0];
    [enc dispatchThreadgroups:MTLSizeMake(ctx->gpu_tgs, 1, 1)
        threadsPerThreadgroup:MTLSizeMake(ctx->tg_size, 1, 1)];
}

static inline void encode_mtl4_pass(MetalCtx* ctx, id<MTL4ComputeCommandEncoder> enc4) {
    [enc4 setComputePipelineState:ctx->pso_fused];
    [enc4 setArgumentTable:ctx->arg_p1];
    [enc4 setThreadgroupMemoryLength:ctx->tg_mem_bytes atIndex:0];
    [enc4 dispatchThreadgroups:MTLSizeMake(ctx->gpu_tgs, 1, 1)
         threadsPerThreadgroup:MTLSizeMake(ctx->tg_size, 1, 1)];
}

void metal_warmup(MetalCtx* ctx, uint32_t iters) {
    @autoreleasepool {
        if (ctx->use_mtl4) {
            [ctx->alloc4[0] reset];
            [ctx->cmd4[0] beginCommandBufferWithAllocator:ctx->alloc4[0]];
            id<MTL4ComputeCommandEncoder> enc4 = [ctx->cmd4[0] computeCommandEncoder];
            for (uint32_t i = 0; i < iters; ++i) {
                encode_mtl4_pass(ctx, enc4);
            }
            [enc4 endEncoding];
            [ctx->cmd4[0] endCommandBuffer];
            id<MTL4CommandBuffer> cb = ctx->cmd4[0];
            uint64_t target = ++ctx->event_val;
            [ctx->queue4 commit:&cb count:1];
            [ctx->queue4 signalEvent:ctx->event value:target];
            while (ctx->event_val_imp(ctx->event, ctx->event_val_sel) < target) {
                __builtin_arm_yield();
            }
            start_cpu_workers(ctx);
            return;
        }
        id<MTLCommandBuffer> cmd = [ctx->queue commandBufferWithUnretainedReferences];
        id<MTLComputeCommandEncoder> enc = [cmd computeCommandEncoder];
        for (uint32_t i = 0; i < iters; ++i) {
            encode_blake3_passes(ctx, enc);
        }
        [enc endEncoding];
        [cmd commit];
        [cmd waitUntilCompleted];
        start_cpu_workers(ctx);
        if (ctx->profile) {
            double gpu_ms = ([cmd GPUEndTime] - [cmd GPUStartTime]) * 1000.0;
            fprintf(stderr, "Warmup (%u iters): total GPU=%.4fms (%.4fms/iter)\n", iters, gpu_ms, gpu_ms / iters);
        }
    }
}

void metal_hash_blake3(MetalCtx* ctx, uint8_t out_digest[32]) {
    if (ctx->use_mtl4) {
        double t0 = ctx->profile ? uptime_ms_c() : 0.0;
        uint32_t s = (ctx->slot4++) & (MTL4_SLOTS - 1u);
        [ctx->alloc4[s] reset];
        [ctx->cmd4[s] beginCommandBufferWithAllocator:ctx->alloc4[s]];
        id<MTL4ComputeCommandEncoder> enc4 = [ctx->cmd4[s] computeCommandEncoder];
        encode_mtl4_pass(ctx, enc4);
        [enc4 endEncoding];
        [ctx->cmd4[s] endCommandBuffer];
        double t_enc = ctx->profile ? uptime_ms_c() : 0.0;

        id<MTL4CommandBuffer> cb = ctx->cmd4[s];
        uint64_t target = ++ctx->event_val;
        [ctx->queue4 commit:&cb count:1];
        [ctx->queue4 signalEvent:ctx->event value:target];
        double t_com = ctx->profile ? uptime_ms_c() : 0.0;

        cpu_run_tail_parallel(ctx);
        double t_cpu = ctx->profile ? uptime_ms_c() : 0.0;

        SignaledValueIMP get_val = ctx->event_val_imp;
        SEL sel = ctx->event_val_sel;
        id<MTLSharedEvent> ev = ctx->event;
        while (get_val(ev, sel) < target) {
            __builtin_arm_yield();
        }
        double t_wait = ctx->profile ? uptime_ms_c() : 0.0;

        cpu_reduce_to_root(ctx->out_cvs_ptr, ctx->num_tgs, out_digest);

        if (ctx->profile) {
            double t_end = uptime_ms_c();
            fprintf(stderr, "  [MTL4] tot=%.4f | enc=%.4f com=%.4f cpu=%.4f wait=%.4f red=%.4f\n",
                    t_end - t0, t_enc - t0, t_com - t_enc, t_cpu - t_com, t_wait - t_cpu, t_end - t_wait);
        }
        return;
    }

    @autoreleasepool {
        double t0 = ctx->profile ? uptime_ms_c() : 0.0;
        id<MTLCommandBuffer> cmd = [ctx->queue commandBufferWithUnretainedReferences];
        id<MTLComputeCommandEncoder> enc = [cmd computeCommandEncoder];
        encode_blake3_passes(ctx, enc);
        [enc endEncoding];

        uint64_t target = ++ctx->event_val;
        [cmd encodeSignalEvent:ctx->event value:target];
        double t_enc = ctx->profile ? uptime_ms_c() : 0.0;

        [cmd commit];
        double t_com = ctx->profile ? uptime_ms_c() : 0.0;

        cpu_run_tail_parallel(ctx);
        double t_cpu = ctx->profile ? uptime_ms_c() : 0.0;

        SignaledValueIMP get_val = ctx->event_val_imp;
        SEL sel = ctx->event_val_sel;
        id<MTLSharedEvent> ev = ctx->event;
        while (get_val(ev, sel) < target) {
            __builtin_arm_yield();
        }
        double t_wait = ctx->profile ? uptime_ms_c() : 0.0;

        cpu_reduce_to_root(ctx->out_cvs_ptr, ctx->num_tgs, out_digest);

        if (ctx->profile) {
            double t_end = uptime_ms_c();
            [cmd waitUntilCompleted];
            double gs = [cmd GPUStartTime] * 1000.0;
            double ge = [cmd GPUEndTime] * 1000.0;
            fprintf(stderr, "  tot=%.4f | enc=%.4f com=%.4f com->GS=%.4f GPU=%.4f GE->ev=%.4f cpu=%.4f red=%.4f\n",
                    t_end - t0, t_enc - t0, t_com - t_enc, gs - t_com, ge - gs, t_wait - ge, t_cpu - t_com, t_end - t_wait);
        }
    }
}

void metal_destroy(MetalCtx* ctx) {
    if (!ctx) return;
    if (ctx->workers_started) {
        atomic_store_explicit(&ctx->workers_stop, 1u, memory_order_release);
        for (uint32_t w = 0; w < ctx->cpu_threads - 1u; ++w) {
            pthread_join(ctx->workers[w], NULL);
        }
    }
    @autoreleasepool {
        ctx->device      = nil;
        ctx->queue       = nil;
        ctx->pso_fused   = nil;
        ctx->input_buf   = nil;
        ctx->out_cvs_buf = nil;
        ctx->event       = nil;
        ctx->queue4      = nil;
        for (int i = 0; i < MTL4_SLOTS; ++i) {
            ctx->alloc4[i] = nil;
            ctx->cmd4[i]   = nil;
        }
        ctx->arg_p1      = nil;
        ctx->res_set     = nil;
        free(ctx);
    }
}
