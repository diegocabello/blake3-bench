#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#define CHUNK_LEN 1024
#define BLOCK_LEN 64
#define NUM_CHUNKS 65536
#define BUF_SIZE ((size_t)NUM_CHUNKS * CHUNK_LEN)

#define CHUNK_START (1u << 0)
#define CHUNK_END   (1u << 1)
#define PARENT      (1u << 2)
#define ROOT        (1u << 3)

static const uint32_t IV[8] = {
    0x6A09E667u, 0xBB67AE85u, 0x3C6EF372u, 0xA54FF53Au,
    0x510E527Fu, 0x9B05688Cu, 0x1F83D9ABu, 0x5BE0CD19u,
};

static const uint32_t BLK_FLAGS[16] = {
    CHUNK_START, 0u, 0u, 0u, 0u, 0u, 0u, 0u,
    0u, 0u, 0u, 0u, 0u, 0u, 0u, CHUNK_END,
};

static inline uint32_t rotr32(uint32_t x, uint32_t n) {
    return (x >> n) | (x << (32u - n));
}

#define G(a, b, c, d, mx, my) do { \
    a = (a + mx) + b; d = rotr32(d ^ a, 16); \
    c = c + d;        b = rotr32(b ^ c, 12); \
    a = (a + my) + b; d = rotr32(d ^ a, 8);  \
    c = c + d;        b = rotr32(b ^ c, 7);  \
} while (0)

#define HALF_COL(v, m, i0, i1, i2, i3, i4, i5, i6, i7) do { \
    G(v##0, v##4, v##8,  v##12, m[i0], m[i1]); \
    G(v##1, v##5, v##9,  v##13, m[i2], m[i3]); \
    G(v##2, v##6, v##10, v##14, m[i4], m[i5]); \
    G(v##3, v##7, v##11, v##15, m[i6], m[i7]); \
} while (0)

#define HALF_DIAG(v, m, i8, i9, i10, i11, i12, i13, i14, i15) do { \
    G(v##0, v##5, v##10, v##15, m[i8],  m[i9]);  \
    G(v##1, v##6, v##11, v##12, m[i10], m[i11]); \
    G(v##2, v##7, v##8,  v##13, m[i12], m[i13]); \
    G(v##3, v##4, v##9,  v##14, m[i14], m[i15]); \
} while (0)

#define ROUND2(i0, i1, i2, i3, i4, i5, i6, i7, i8, i9, i10, i11, i12, i13, i14, i15) do { \
    HALF_COL(a, ma, i0, i1, i2, i3, i4, i5, i6, i7); \
    HALF_COL(b, mb, i0, i1, i2, i3, i4, i5, i6, i7); \
    HALF_DIAG(a, ma, i8, i9, i10, i11, i12, i13, i14, i15); \
    HALF_DIAG(b, mb, i8, i9, i10, i11, i12, i13, i14, i15); \
} while (0)

#define ROUND1(i0, i1, i2, i3, i4, i5, i6, i7, i8, i9, i10, i11, i12, i13, i14, i15) do { \
    HALF_COL(a, m, i0, i1, i2, i3, i4, i5, i6, i7); \
    HALF_DIAG(a, m, i8, i9, i10, i11, i12, i13, i14, i15); \
} while (0)

static inline __attribute__((always_inline)) void compress2(
    uint32_t cva[8], uint32_t cvb[8],
    const uint32_t * restrict ma, const uint32_t * restrict mb,
    uint32_t ct0, uint32_t ct1, uint32_t flags
) {
    uint32_t a0 = cva[0], a1 = cva[1], a2 = cva[2], a3 = cva[3];
    uint32_t a4 = cva[4], a5 = cva[5], a6 = cva[6], a7 = cva[7];
    uint32_t a8 = IV[0], a9 = IV[1], a10 = IV[2], a11 = IV[3];
    uint32_t a12 = ct0, a13 = 0u, a14 = BLOCK_LEN, a15 = flags;

    uint32_t b0 = cvb[0], b1 = cvb[1], b2 = cvb[2], b3 = cvb[3];
    uint32_t b4 = cvb[4], b5 = cvb[5], b6 = cvb[6], b7 = cvb[7];
    uint32_t b8 = IV[0], b9 = IV[1], b10 = IV[2], b11 = IV[3];
    uint32_t b12 = ct1, b13 = 0u, b14 = BLOCK_LEN, b15 = flags;

    ROUND2( 0,  1,  2,  3,  4,  5,  6,  7,  8,  9, 10, 11, 12, 13, 14, 15);
    ROUND2( 2,  6,  3, 10,  7,  0,  4, 13,  1, 11, 12,  5,  9, 14, 15,  8);
    ROUND2( 3,  4, 10, 12, 13,  2,  7, 14,  6,  5,  9,  0, 11, 15,  8,  1);
    ROUND2(10,  7, 12,  9, 14,  3, 13, 15,  4,  0, 11,  2,  5,  8,  1,  6);
    ROUND2(12, 13,  9, 11, 15, 10, 14,  8,  7,  2,  5,  3,  0,  1,  6,  4);
    ROUND2( 9, 14, 11,  5,  8, 12, 15,  1, 13,  3,  0, 10,  2,  6,  4,  7);
    ROUND2(11, 15,  5,  0,  1,  9,  8,  6, 14, 10,  2, 12,  3,  4,  7, 13);

    cva[0] = a0 ^ a8;  cva[1] = a1 ^ a9;  cva[2] = a2 ^ a10; cva[3] = a3 ^ a11;
    cva[4] = a4 ^ a12; cva[5] = a5 ^ a13; cva[6] = a6 ^ a14; cva[7] = a7 ^ a15;
    cvb[0] = b0 ^ b8;  cvb[1] = b1 ^ b9;  cvb[2] = b2 ^ b10; cvb[3] = b3 ^ b11;
    cvb[4] = b4 ^ b12; cvb[5] = b5 ^ b13; cvb[6] = b6 ^ b14; cvb[7] = b7 ^ b15;
}

static void compress1(const uint32_t * restrict m, uint32_t flags, uint32_t out[8]) {
    uint32_t a0 = IV[0], a1 = IV[1], a2 = IV[2], a3 = IV[3];
    uint32_t a4 = IV[4], a5 = IV[5], a6 = IV[6], a7 = IV[7];
    uint32_t a8 = IV[0], a9 = IV[1], a10 = IV[2], a11 = IV[3];
    uint32_t a12 = 0, a13 = 0, a14 = BLOCK_LEN, a15 = flags;

    ROUND1( 0,  1,  2,  3,  4,  5,  6,  7,  8,  9, 10, 11, 12, 13, 14, 15);
    ROUND1( 2,  6,  3, 10,  7,  0,  4, 13,  1, 11, 12,  5,  9, 14, 15,  8);
    ROUND1( 3,  4, 10, 12, 13,  2,  7, 14,  6,  5,  9,  0, 11, 15,  8,  1);
    ROUND1(10,  7, 12,  9, 14,  3, 13, 15,  4,  0, 11,  2,  5,  8,  1,  6);
    ROUND1(12, 13,  9, 11, 15, 10, 14,  8,  7,  2,  5,  3,  0,  1,  6,  4);
    ROUND1( 9, 14, 11,  5,  8, 12, 15,  1, 13,  3,  0, 10,  2,  6,  4,  7);
    ROUND1(11, 15,  5,  0,  1,  9,  8,  6, 14, 10,  2, 12,  3,  4,  7, 13);

    out[0] = a0 ^ a8;  out[1] = a1 ^ a9;  out[2] = a2 ^ a10; out[3] = a3 ^ a11;
    out[4] = a4 ^ a12; out[5] = a5 ^ a13; out[6] = a6 ^ a14; out[7] = a7 ^ a15;
}

static __attribute__((noinline)) void hash2_chunks(
    const uint8_t * restrict chunk0, const uint8_t * restrict chunk1,
    uint64_t idx0, uint32_t out0[8], uint32_t out1[8]
) {
    uint32_t cv0[8] = { IV[0], IV[1], IV[2], IV[3], IV[4], IV[5], IV[6], IV[7] };
    uint32_t cv1[8] = { IV[0], IV[1], IV[2], IV[3], IV[4], IV[5], IV[6], IV[7] };
    const uint32_t * restrict b0 = (const uint32_t *)chunk0;
    const uint32_t * restrict b1 = (const uint32_t *)chunk1;
    for (int blk = 0; blk < 16; blk++) {
        uint32_t flags = (blk == 0) ? CHUNK_START : ((blk == 15) ? CHUNK_END : 0u);
        compress2(cv0, cv1, b0 + blk * 16, b1 + blk * 16, idx0, idx0 + 1, flags);
    }
    memcpy(out0, cv0, sizeof(cv0));
    memcpy(out1, cv1, sizeof(cv1));
}

static __attribute__((noinline)) void compress2_parents(
    const uint32_t * restrict ma, const uint32_t * restrict mb,
    uint32_t outa[8], uint32_t outb[8]
) {
    uint32_t cva[8] = { IV[0], IV[1], IV[2], IV[3], IV[4], IV[5], IV[6], IV[7] };
    uint32_t cvb[8] = { IV[0], IV[1], IV[2], IV[3], IV[4], IV[5], IV[6], IV[7] };
    compress2(cva, cvb, ma, mb, 0, 0, PARENT);
    memcpy(outa, cva, sizeof(cva));
    memcpy(outb, cvb, sizeof(cvb));
}

static void blake3_hash_buf(const uint8_t * restrict buf, size_t num_chunks, uint32_t * restrict cvs, uint8_t out[32]) {
    (void)cvs;
    uint32_t stack[17][8];
    int sp = 0;
    for (size_t c = 0; c < num_chunks; c += 32) {
        uint32_t lv[32][8];
        for (size_t i = 0; i < 32; i += 2) {
            hash2_chunks(buf + (c + i) * CHUNK_LEN, buf + (c + i + 1) * CHUNK_LEN, (uint64_t)(c + i), lv[i], lv[i + 1]);
        }
        uint32_t nxt[16][8];
        for (size_t i = 0; i < 32; i += 4) {
            compress2_parents(lv[i], lv[i + 2], nxt[i >> 1], nxt[(i >> 1) + 1]);
        }
        for (size_t i = 0; i < 16; i += 4) {
            compress2_parents(nxt[i], nxt[i + 2], lv[i >> 1], lv[(i >> 1) + 1]);
        }
        for (size_t i = 0; i < 8; i += 4) {
            compress2_parents(lv[i], lv[i + 2], nxt[i >> 1], nxt[(i >> 1) + 1]);
        }
        compress2_parents(nxt[0], nxt[2], lv[0], lv[1]);

        uint32_t cv[8];
        uint32_t flags = (c + 32 == num_chunks && sp == 0) ? (PARENT | ROOT) : PARENT;
        compress1(lv[0], flags, cv);

        size_t total = (c + 32) >> 5;
        while ((total & 1u) == 0u) {
            sp--;
            uint32_t pb[16];
            memcpy(pb, stack[sp], 32);
            memcpy(pb + 8, cv, 32);
            flags = (c + 32 == num_chunks && sp == 0) ? (PARENT | ROOT) : PARENT;
            compress1(pb, flags, cv);
            total >>= 1;
        }
        memcpy(stack[sp], cv, sizeof(cv));
        sp++;
    }
    memcpy(out, stack[0], 32);
}

static double now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1000.0 + (double)ts.tv_nsec / 1e6;
}

static int cmp_double(const void *a, const void *b) {
    double da = *(const double *)a, db = *(const double *)b;
    return (da > db) - (da < db);
}

int main(void) {
    uint8_t *buf = (uint8_t *)malloc(BUF_SIZE);
    uint32_t *cvs = (uint32_t *)malloc((size_t)NUM_CHUNKS * 8 * sizeof(uint32_t));
    if (!buf || !cvs) return 1;
    for (size_t i = 0; i < BUF_SIZE; i++) buf[i] = (uint8_t)(i % 251);

    uint8_t out[32];
    blake3_hash_buf(buf, NUM_CHUNKS, cvs, out); // warmup

    double times[7];
    for (int r = 0; r < 7; r++) {
        double t0 = now_ms();
        blake3_hash_buf(buf, NUM_CHUNKS, cvs, out);
        times[r] = now_ms() - t0;
    }
    qsort(times, 7, sizeof(double), cmp_double);

    printf("HASH: ");
    for (int i = 0; i < 32; i++) printf("%02x", out[i]);
    printf("\nTIME_MS: %.4f\n", times[3]);

    free(buf);
    free(cvs);
    return 0;
}
