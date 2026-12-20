#include <arm_neon.h>
#include <dispatch/dispatch.h>
#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <vector>

static constexpr size_t CHUNK_LEN = 1024;
static constexpr size_t BLOCK_LEN = 64;
static constexpr size_t NUM_CHUNKS = 65536;
static constexpr size_t BUF_SIZE = NUM_CHUNKS * CHUNK_LEN;

static constexpr size_t TILE_CHUNKS = 128;
static constexpr size_t NUM_TILES = NUM_CHUNKS / TILE_CHUNKS;
static constexpr size_t NUM_THREADS = 10;

static constexpr uint32_t CHUNK_START = 1u << 0;
static constexpr uint32_t CHUNK_END   = 1u << 1;
static constexpr uint32_t PARENT      = 1u << 2;
static constexpr uint32_t ROOT        = 1u << 3;

static constexpr uint32_t IV[8] = {
    0x6A09E667u, 0xBB67AE85u, 0x3C6EF372u, 0xA54FF53Au,
    0x510E527Fu, 0x9B05688Cu, 0x1F83D9ABu, 0x5BE0CD19u,
};

static inline __attribute__((always_inline)) uint32x4_t rotr16(uint32x4_t v) {
    return vreinterpretq_u32_u16(vrev32q_u16(vreinterpretq_u16_u32(v)));
}

static inline __attribute__((always_inline)) uint32x4_t rotr12(uint32x4_t v) {
    return vsliq_n_u32(vshrq_n_u32(v, 12), v, 20);
}

static inline __attribute__((always_inline)) uint32x4_t rotr8(uint32x4_t v, uint8x16_t tbl) {
    return vreinterpretq_u32_u8(vqtbl1q_u8(vreinterpretq_u8_u32(v), tbl));
}

static inline __attribute__((always_inline)) uint32x4_t rotr7(uint32x4_t v) {
    return vsliq_n_u32(vshrq_n_u32(v, 7), v, 25);
}

static inline __attribute__((always_inline)) void transpose4x4(
    uint32x4_t &r0, uint32x4_t &r1, uint32x4_t &r2, uint32x4_t &r3
) {
    uint32x4_t t0 = vtrn1q_u32(r0, r1);
    uint32x4_t t1 = vtrn2q_u32(r0, r1);
    uint32x4_t t2 = vtrn1q_u32(r2, r3);
    uint32x4_t t3 = vtrn2q_u32(r2, r3);
    r0 = vreinterpretq_u32_u64(vzip1q_u64(vreinterpretq_u64_u32(t0), vreinterpretq_u64_u32(t2)));
    r1 = vreinterpretq_u32_u64(vzip1q_u64(vreinterpretq_u64_u32(t1), vreinterpretq_u64_u32(t3)));
    r2 = vreinterpretq_u32_u64(vzip2q_u64(vreinterpretq_u64_u32(t0), vreinterpretq_u64_u32(t2)));
    r3 = vreinterpretq_u32_u64(vzip2q_u64(vreinterpretq_u64_u32(t1), vreinterpretq_u64_u32(t3)));
}

static inline __attribute__((always_inline)) void store_cv4(uint32x4_t cv[8], uint32_t *out) {
    transpose4x4(cv[0], cv[1], cv[2], cv[3]);
    transpose4x4(cv[4], cv[5], cv[6], cv[7]);
    vst1q_u32(out +  0, cv[0]); vst1q_u32(out +  4, cv[4]);
    vst1q_u32(out +  8, cv[1]); vst1q_u32(out + 12, cv[5]);
    vst1q_u32(out + 16, cv[2]); vst1q_u32(out + 20, cv[6]);
    vst1q_u32(out + 24, cv[3]); vst1q_u32(out + 28, cv[7]);
}

#define G4_PAIR(v, a0, a1, b0, b1, c0, c1, d0, d1, x0, y0, x1, y1) do { \
    v[a0] = vaddq_u32(vaddq_u32(v[a0], x0), v[b0]); \
    v[a1] = vaddq_u32(vaddq_u32(v[a1], x1), v[b1]); \
    v[d0] = rotr16(veorq_u32(v[d0], v[a0])); \
    v[d1] = rotr16(veorq_u32(v[d1], v[a1])); \
    v[c0] = vaddq_u32(v[c0], v[d0]); \
    v[c1] = vaddq_u32(v[c1], v[d1]); \
    v[b0] = rotr12(veorq_u32(v[b0], v[c0])); \
    v[b1] = rotr12(veorq_u32(v[b1], v[c1])); \
    v[a0] = vaddq_u32(vaddq_u32(v[a0], y0), v[b0]); \
    v[a1] = vaddq_u32(vaddq_u32(v[a1], y1), v[b1]); \
    v[d0] = rotr8(veorq_u32(v[d0], v[a0]), rot8_tbl); \
    v[d1] = rotr8(veorq_u32(v[d1], v[a1]), rot8_tbl); \
    v[c0] = vaddq_u32(v[c0], v[d0]); \
    v[c1] = vaddq_u32(v[c1], v[d1]); \
    v[b0] = rotr7(veorq_u32(v[b0], v[c0])); \
    v[b1] = rotr7(veorq_u32(v[b1], v[c1])); \
} while (0)

#define HALF_ROUND4_ARR(v, x0, y0, x1, y1, x2, y2, x3, y3) do { \
    G4_PAIR(v, 0, 1, 4, 5,  8,  9, 12, 13, x0, y0, x1, y1); \
    G4_PAIR(v, 2, 3, 6, 7, 10, 11, 14, 15, x2, y2, x3, y3); \
} while (0)

#define HALF_ROUND4_DIAG(v, x0, y0, x1, y1, x2, y2, x3, y3) do { \
    G4_PAIR(v, 0, 1, 5, 6, 10, 11, 15, 12, x0, y0, x1, y1); \
    G4_PAIR(v, 2, 3, 7, 4,  8,  9, 13, 14, x2, y2, x3, y3); \
} while (0)

#define ROUND4_ARR(v, m, i0, i1, i2, i3, i4, i5, i6, i7, i8, i9, i10, i11, i12, i13, i14, i15) do { \
    HALF_ROUND4_ARR(v, m[i0], m[i1], m[i2], m[i3], m[i4], m[i5], m[i6], m[i7]); \
    HALF_ROUND4_DIAG(v, m[i8], m[i9], m[i10], m[i11], m[i12], m[i13], m[i14], m[i15]); \
} while (0)

#define ROUND8_INTERLEAVED(va, ma, vb, mb, i0, i1, i2, i3, i4, i5, i6, i7, i8, i9, i10, i11, i12, i13, i14, i15) do { \
    HALF_ROUND4_ARR(va, ma[i0], ma[i1], ma[i2], ma[i3], ma[i4], ma[i5], ma[i6], ma[i7]); \
    HALF_ROUND4_ARR(vb, mb[i0], mb[i1], mb[i2], mb[i3], mb[i4], mb[i5], mb[i6], mb[i7]); \
    HALF_ROUND4_DIAG(va, ma[i8], ma[i9], ma[i10], ma[i11], ma[i12], ma[i13], ma[i14], ma[i15]); \
    HALF_ROUND4_DIAG(vb, mb[i8], mb[i9], mb[i10], mb[i11], mb[i12], mb[i13], mb[i14], mb[i15]); \
} while (0)

static inline __attribute__((always_inline)) void load_msg4(
    const uint32_t *w0, const uint32_t *w1, const uint32_t *w2, const uint32_t *w3,
    uint32x4_t m[16]
) {
    for (int g = 0; g < 16; g += 4) {
        uint32x4_t r0 = vld1q_u32(w0 + g);
        uint32x4_t r1 = vld1q_u32(w1 + g);
        uint32x4_t r2 = vld1q_u32(w2 + g);
        uint32x4_t r3 = vld1q_u32(w3 + g);
        transpose4x4(r0, r1, r2, r3);
        m[g + 0] = r0; m[g + 1] = r1; m[g + 2] = r2; m[g + 3] = r3;
    }
}

static __attribute__((noinline)) void compress8_block(
    uint32x4_t cva[8], uint32x4_t cvb[8],
    const uint32_t *w0, const uint32_t *w1, const uint32_t *w2, const uint32_t *w3,
    const uint32_t *w4, const uint32_t *w5, const uint32_t *w6, const uint32_t *w7,
    uint32x4_t ta0, uint32x4_t tb0, uint32x4_t t1, uint32x4_t blen, uint32x4_t fl,
    uint8x16_t rot8_tbl
) {
    uint32x4_t ma[16], mb[16];
    load_msg4(w0, w1, w2, w3, ma);
    load_msg4(w4, w5, w6, w7, mb);

    uint32x4_t iv0 = vdupq_n_u32(IV[0]), iv1 = vdupq_n_u32(IV[1]);
    uint32x4_t iv2 = vdupq_n_u32(IV[2]), iv3 = vdupq_n_u32(IV[3]);

    uint32x4_t va[16] = {
        cva[0], cva[1], cva[2], cva[3], cva[4], cva[5], cva[6], cva[7],
        iv0, iv1, iv2, iv3, ta0, t1, blen, fl
    };
    uint32x4_t vb[16] = {
        cvb[0], cvb[1], cvb[2], cvb[3], cvb[4], cvb[5], cvb[6], cvb[7],
        iv0, iv1, iv2, iv3, tb0, t1, blen, fl
    };

    ROUND8_INTERLEAVED(va, ma, vb, mb,  0,  1,  2,  3,  4,  5,  6,  7,  8,  9, 10, 11, 12, 13, 14, 15);
    ROUND8_INTERLEAVED(va, ma, vb, mb,  2,  6,  3, 10,  7,  0,  4, 13,  1, 11, 12,  5,  9, 14, 15,  8);
    ROUND8_INTERLEAVED(va, ma, vb, mb,  3,  4, 10, 12, 13,  2,  7, 14,  6,  5,  9,  0, 11, 15,  8,  1);
    ROUND8_INTERLEAVED(va, ma, vb, mb, 10,  7, 12,  9, 14,  3, 13, 15,  4,  0, 11,  2,  5,  8,  1,  6);
    ROUND8_INTERLEAVED(va, ma, vb, mb, 12, 13,  9, 11, 15, 10, 14,  8,  7,  2,  5,  3,  0,  1,  6,  4);
    ROUND8_INTERLEAVED(va, ma, vb, mb,  9, 14, 11,  5,  8, 12, 15,  1, 13,  3,  0, 10,  2,  6,  4,  7);
    ROUND8_INTERLEAVED(va, ma, vb, mb, 11, 15,  5,  0,  1,  9,  8,  6, 14, 10,  2, 12,  3,  4,  7, 13);

    for (int i = 0; i < 8; i++) {
        cva[i] = veorq_u32(va[i], va[i + 8]);
        cvb[i] = veorq_u32(vb[i], vb[i + 8]);
    }
}

static void hash8_chunks(const uint8_t *base, uint64_t counter_base, uint32_t *out_cvs) {
    static const uint8_t rot8_arr[16] = {
        1, 2, 3, 0, 5, 6, 7, 4, 9, 10, 11, 8, 13, 14, 15, 12
    };
    const uint8x16_t rot8_tbl = vld1q_u8(rot8_arr);

    uint32x4_t cva[8], cvb[8];
    for (int i = 0; i < 8; i++) {
        cva[i] = vdupq_n_u32(IV[i]);
        cvb[i] = cva[i];
    }

    const uint32_t ctr_a[4] = {
        (uint32_t)(counter_base + 0), (uint32_t)(counter_base + 1),
        (uint32_t)(counter_base + 2), (uint32_t)(counter_base + 3)
    };
    const uint32_t ctr_b[4] = {
        (uint32_t)(counter_base + 4), (uint32_t)(counter_base + 5),
        (uint32_t)(counter_base + 6), (uint32_t)(counter_base + 7)
    };
    const uint32x4_t ta0 = vld1q_u32(ctr_a);
    const uint32x4_t tb0 = vld1q_u32(ctr_b);
    const uint32x4_t t1 = vdupq_n_u32(0);
    const uint32x4_t blen = vdupq_n_u32(BLOCK_LEN);
    const uint32x4_t fl_start = vdupq_n_u32(CHUNK_START);
    const uint32x4_t fl_mid   = vdupq_n_u32(0);
    const uint32x4_t fl_end   = vdupq_n_u32(CHUNK_END);

    const uint32_t *w0 = reinterpret_cast<const uint32_t *>(base + 0 * CHUNK_LEN);
    const uint32_t *w1 = reinterpret_cast<const uint32_t *>(base + 1 * CHUNK_LEN);
    const uint32_t *w2 = reinterpret_cast<const uint32_t *>(base + 2 * CHUNK_LEN);
    const uint32_t *w3 = reinterpret_cast<const uint32_t *>(base + 3 * CHUNK_LEN);
    const uint32_t *w4 = reinterpret_cast<const uint32_t *>(base + 4 * CHUNK_LEN);
    const uint32_t *w5 = reinterpret_cast<const uint32_t *>(base + 5 * CHUNK_LEN);
    const uint32_t *w6 = reinterpret_cast<const uint32_t *>(base + 6 * CHUNK_LEN);
    const uint32_t *w7 = reinterpret_cast<const uint32_t *>(base + 7 * CHUNK_LEN);

    compress8_block(cva, cvb, w0, w1, w2, w3, w4, w5, w6, w7,
                    ta0, tb0, t1, blen, fl_start, rot8_tbl);
    for (int blk = 1; blk < 15; blk++) {
        size_t off = (size_t)blk * 16;
        compress8_block(cva, cvb,
                        w0 + off, w1 + off, w2 + off, w3 + off,
                        w4 + off, w5 + off, w6 + off, w7 + off,
                        ta0, tb0, t1, blen, fl_mid, rot8_tbl);
    }
    compress8_block(cva, cvb,
                    w0 + 15 * 16, w1 + 15 * 16, w2 + 15 * 16, w3 + 15 * 16,
                    w4 + 15 * 16, w5 + 15 * 16, w6 + 15 * 16, w7 + 15 * 16,
                    ta0, tb0, t1, blen, fl_end, rot8_tbl);

    store_cv4(cva, out_cvs +  0);
    store_cv4(cvb, out_cvs + 32);
}

static void hash8_parents(const uint32_t *in_cvs, uint32_t *out_cvs, size_t num_parents) {
    static const uint8_t rot8_arr[16] = {
        1, 2, 3, 0, 5, 6, 7, 4, 9, 10, 11, 8, 13, 14, 15, 12
    };
    const uint8x16_t rot8_tbl = vld1q_u8(rot8_arr);
    const uint32x4_t iv[8] = {
        vdupq_n_u32(IV[0]), vdupq_n_u32(IV[1]), vdupq_n_u32(IV[2]), vdupq_n_u32(IV[3]),
        vdupq_n_u32(IV[4]), vdupq_n_u32(IV[5]), vdupq_n_u32(IV[6]), vdupq_n_u32(IV[7]),
    };
    const uint32x4_t zero = vdupq_n_u32(0);
    const uint32x4_t blen = vdupq_n_u32(BLOCK_LEN);
    const uint32x4_t fl = vdupq_n_u32(PARENT);

    for (size_t i = 0; i < num_parents; i += 8) {
        uint32x4_t cva[8], cvb[8];
        for (int k = 0; k < 8; k++) { cva[k] = iv[k]; cvb[k] = iv[k]; }
        compress8_block(cva, cvb,
                        in_cvs + (i + 0) * 16, in_cvs + (i + 1) * 16,
                        in_cvs + (i + 2) * 16, in_cvs + (i + 3) * 16,
                        in_cvs + (i + 4) * 16, in_cvs + (i + 5) * 16,
                        in_cvs + (i + 6) * 16, in_cvs + (i + 7) * 16,
                        zero, zero, zero, blen, fl, rot8_tbl);
        store_cv4(cva, out_cvs + (i + 0) * 8);
        store_cv4(cvb, out_cvs + (i + 4) * 8);
    }
}

static inline uint32_t rotr32(uint32_t x, uint32_t n) {
    return (x >> n) | (x << (32u - n));
}

static void compress_scalar(const uint32_t block_words[16], uint32_t flags, uint32_t out[8]) {
    uint32_t s[16] = {
        IV[0], IV[1], IV[2], IV[3], IV[4], IV[5], IV[6], IV[7],
        IV[0], IV[1], IV[2], IV[3], 0, 0, BLOCK_LEN, flags
    };
    static constexpr int P[7][16] = {
        { 0,  1,  2,  3,  4,  5,  6,  7,  8,  9, 10, 11, 12, 13, 14, 15},
        { 2,  6,  3, 10,  7,  0,  4, 13,  1, 11, 12,  5,  9, 14, 15,  8},
        { 3,  4, 10, 12, 13,  2,  7, 14,  6,  5,  9,  0, 11, 15,  8,  1},
        {10,  7, 12,  9, 14,  3, 13, 15,  4,  0, 11,  2,  5,  8,  1,  6},
        {12, 13,  9, 11, 15, 10, 14,  8,  7,  2,  5,  3,  0,  1,  6,  4},
        { 9, 14, 11,  5,  8, 12, 15,  1, 13,  3,  0, 10,  2,  6,  4,  7},
        {11, 15,  5,  0,  1,  9,  8,  6, 14, 10,  2, 12,  3,  4,  7, 13},
    };
    auto g = [&](int a, int b, int c, int d, uint32_t mx, uint32_t my) {
        s[a] = s[a] + s[b] + mx; s[d] = rotr32(s[d] ^ s[a], 16);
        s[c] = s[c] + s[d];      s[b] = rotr32(s[b] ^ s[c], 12);
        s[a] = s[a] + s[b] + my; s[d] = rotr32(s[d] ^ s[a], 8);
        s[c] = s[c] + s[d];      s[b] = rotr32(s[b] ^ s[c], 7);
    };
    for (int r = 0; r < 7; r++) {
        g(0, 4,  8, 12, block_words[P[r][0]],  block_words[P[r][1]]);
        g(1, 5,  9, 13, block_words[P[r][2]],  block_words[P[r][3]]);
        g(2, 6, 10, 14, block_words[P[r][4]],  block_words[P[r][5]]);
        g(3, 7, 11, 15, block_words[P[r][6]],  block_words[P[r][7]]);
        g(0, 5, 10, 15, block_words[P[r][8]],  block_words[P[r][9]]);
        g(1, 6, 11, 12, block_words[P[r][10]], block_words[P[r][11]]);
        g(2, 7,  8, 13, block_words[P[r][12]], block_words[P[r][13]]);
        g(3, 4,  9, 14, block_words[P[r][14]], block_words[P[r][15]]);
    }
    for (int i = 0; i < 8; i++) out[i] = s[i] ^ s[i + 8];
}

static inline void reduce_cvs(uint32_t *cvs, size_t count, bool is_root) {
    while (count > 1) {
        size_t next = count / 2;
        if (next >= 8) {
            hash8_parents(cvs, cvs, next);
        } else {
            uint32_t flags = (is_root && next == 1) ? (PARENT | ROOT) : PARENT;
            for (size_t i = 0; i < next; i++) {
                compress_scalar(cvs + i * 16, flags, cvs + i * 8);
            }
        }
        count = next;
    }
}

static void hash_tile(const uint8_t *buf, size_t tile_idx, uint32_t *tile_out_cv) {
    alignas(64) uint32_t local_cvs[TILE_CHUNKS * 8];
    const size_t chunk_base = tile_idx * TILE_CHUNKS;
    const uint8_t *tile_ptr = buf + chunk_base * CHUNK_LEN;
    for (size_t c = 0; c < TILE_CHUNKS; c += 8) {
        hash8_chunks(tile_ptr + c * CHUNK_LEN, static_cast<uint64_t>(chunk_base + c), local_cvs + c * 8);
    }
    reduce_cvs(local_cvs, TILE_CHUNKS, false);
    std::memcpy(tile_out_cv, local_cvs, 32);
}

struct WorkCtx {
    const uint8_t *buf;
    uint32_t *tile_cvs;
    alignas(128) std::atomic<size_t> next_tile;
};

static void tile_worker(void *raw, size_t) {
    auto *ctx = static_cast<WorkCtx *>(raw);
    for (;;) {
        size_t t = ctx->next_tile.fetch_add(1, std::memory_order_relaxed);
        if (t >= NUM_TILES) break;
        hash_tile(ctx->buf, t, ctx->tile_cvs + t * 8);
    }
}

static void blake3_neon_mt(dispatch_queue_t q, const uint8_t *buf, uint32_t *tile_cvs, uint8_t out[32]) {
    WorkCtx ctx{buf, tile_cvs, {0}};
    dispatch_apply_f(NUM_THREADS, q, &ctx, tile_worker);
    reduce_cvs(tile_cvs, NUM_TILES, true);
    std::memcpy(out, tile_cvs, 32);
}

int main() {
    std::vector<uint8_t> buf(BUF_SIZE);
    alignas(128) uint32_t tile_cvs[NUM_TILES * 8];
    for (size_t i = 0; i < BUF_SIZE; i++) buf[i] = static_cast<uint8_t>(i % 251);

    dispatch_queue_t q = dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0);

    uint8_t out[32];
    blake3_neon_mt(q, buf.data(), tile_cvs, out); // warmup 1
    blake3_neon_mt(q, buf.data(), tile_cvs, out); // warmup 2

    double times[7];
    for (int r = 0; r < 7; r++) {
        auto t0 = std::chrono::steady_clock::now();
        blake3_neon_mt(q, buf.data(), tile_cvs, out);
        auto t1 = std::chrono::steady_clock::now();
        times[r] = std::chrono::duration<double, std::milli>(t1 - t0).count();
    }
    std::sort(times, times + 7);

    std::printf("HASH: ");
    for (int i = 0; i < 32; i++) std::printf("%02x", out[i]);
    std::printf("\nTIME_MS: %.4f\n", times[3]);
    return 0;
}
