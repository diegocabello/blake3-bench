import std.time

const ChunkLen: int = 1024
const BlockLen: int = 64
const NumChunks: int = 65536
const BufSize: int = NumChunks * ChunkLen

const ChunkStart: u32 = 1
const ChunkEnd: u32 = 2
const Parent: u32 = 4
const Root: u32 = 8

const Iv: [8]u32 = [
    0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A,
    0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19,
]

Rotr32(x: u32, n: u32): u32 {
    return (x >> n) | (x << (32 - n))
}

LoadLe32(b: []u8, off: int): u32 {
    return u32(b[off]) | (u32(b[off + 1]) << 8) | (u32(b[off + 2]) << 16) | (u32(b[off + 3]) << 24)
}

G(a: mut u32, b: mut u32, c: mut u32, d: mut u32, mx: u32, my: u32) {
    *a = (*a +% mx) +% *b
    *d = Rotr32(*d ^ *a, 16)
    *c = *c +% *d
    *b = Rotr32(*b ^ *c, 12)
    *a = (*a +% my) +% *b
    *d = Rotr32(*d ^ *a, 8)
    *c = *c +% *d
    *b = Rotr32(*b ^ *c, 7)
}

Hash2Chunks(blk2: []u8, chunk_index: u32): (left: [8]u32, right: [8]u32) {
    if blk2.Len() < 2 * ChunkLen {
        return (left: [0; 8], right: [0; 8])
    }
    var cva0 := Iv[0]
    var cva1 := Iv[1]
    var cva2 := Iv[2]
    var cva3 := Iv[3]
    var cva4 := Iv[4]
    var cva5 := Iv[5]
    var cva6 := Iv[6]
    var cva7 := Iv[7]

    var cvb0 := Iv[0]
    var cvb1 := Iv[1]
    var cvb2 := Iv[2]
    var cvb3 := Iv[3]
    var cvb4 := Iv[4]
    var cvb5 := Iv[5]
    var cvb6 := Iv[6]
    var cvb7 := Iv[7]

    idx_b := chunk_index +% 1

    for b in 0..16 {
        off_a := b * BlockLen
        off_b := ChunkLen + off_a
        ma0 := LoadLe32(blk2, off_a + 0)
        ma1 := LoadLe32(blk2, off_a + 4)
        ma2 := LoadLe32(blk2, off_a + 8)
        ma3 := LoadLe32(blk2, off_a + 12)
        ma4 := LoadLe32(blk2, off_a + 16)
        ma5 := LoadLe32(blk2, off_a + 20)
        ma6 := LoadLe32(blk2, off_a + 24)
        ma7 := LoadLe32(blk2, off_a + 28)
        ma8 := LoadLe32(blk2, off_a + 32)
        ma9 := LoadLe32(blk2, off_a + 36)
        ma10 := LoadLe32(blk2, off_a + 40)
        ma11 := LoadLe32(blk2, off_a + 44)
        ma12 := LoadLe32(blk2, off_a + 48)
        ma13 := LoadLe32(blk2, off_a + 52)
        ma14 := LoadLe32(blk2, off_a + 56)
        ma15 := LoadLe32(blk2, off_a + 60)

        mb0 := LoadLe32(blk2, off_b + 0)
        mb1 := LoadLe32(blk2, off_b + 4)
        mb2 := LoadLe32(blk2, off_b + 8)
        mb3 := LoadLe32(blk2, off_b + 12)
        mb4 := LoadLe32(blk2, off_b + 16)
        mb5 := LoadLe32(blk2, off_b + 20)
        mb6 := LoadLe32(blk2, off_b + 24)
        mb7 := LoadLe32(blk2, off_b + 28)
        mb8 := LoadLe32(blk2, off_b + 32)
        mb9 := LoadLe32(blk2, off_b + 36)
        mb10 := LoadLe32(blk2, off_b + 40)
        mb11 := LoadLe32(blk2, off_b + 44)
        mb12 := LoadLe32(blk2, off_b + 48)
        mb13 := LoadLe32(blk2, off_b + 52)
        mb14 := LoadLe32(blk2, off_b + 56)
        mb15 := LoadLe32(blk2, off_b + 60)

        var flags: u32 = 0
        if b == 0 {
            flags = ChunkStart
        }
        if b == 15 {
            flags = ChunkEnd
        }

        var a0 := cva0
        var a1 := cva1
        var a2 := cva2
        var a3 := cva3
        var a4 := cva4
        var a5 := cva5
        var a6 := cva6
        var a7 := cva7
        var a8 := Iv[0]
        var a9 := Iv[1]
        var a10 := Iv[2]
        var a11 := Iv[3]
        var a12 := chunk_index
        var a13: u32 = 0
        var a14: u32 = u32(BlockLen)
        var a15 := flags

        var b0 := cvb0
        var b1 := cvb1
        var b2 := cvb2
        var b3 := cvb3
        var b4 := cvb4
        var b5 := cvb5
        var b6 := cvb6
        var b7 := cvb7
        var b8 := Iv[0]
        var b9 := Iv[1]
        var b10 := Iv[2]
        var b11 := Iv[3]
        var b12 := idx_b
        var b13: u32 = 0
        var b14: u32 = u32(BlockLen)
        var b15 := flags

        // Round 0
        G(mut a0, mut a4, mut a8, mut a12, ma0, ma1)
        G(mut b0, mut b4, mut b8, mut b12, mb0, mb1)
        G(mut a1, mut a5, mut a9, mut a13, ma2, ma3)
        G(mut b1, mut b5, mut b9, mut b13, mb2, mb3)
        G(mut a2, mut a6, mut a10, mut a14, ma4, ma5)
        G(mut b2, mut b6, mut b10, mut b14, mb4, mb5)
        G(mut a3, mut a7, mut a11, mut a15, ma6, ma7)
        G(mut b3, mut b7, mut b11, mut b15, mb6, mb7)
        G(mut a0, mut a5, mut a10, mut a15, ma8, ma9)
        G(mut b0, mut b5, mut b10, mut b15, mb8, mb9)
        G(mut a1, mut a6, mut a11, mut a12, ma10, ma11)
        G(mut b1, mut b6, mut b11, mut b12, mb10, mb11)
        G(mut a2, mut a7, mut a8, mut a13, ma12, ma13)
        G(mut b2, mut b7, mut b8, mut b13, mb12, mb13)
        G(mut a3, mut a4, mut a9, mut a14, ma14, ma15)
        G(mut b3, mut b4, mut b9, mut b14, mb14, mb15)

        // Round 1
        G(mut a0, mut a4, mut a8, mut a12, ma2, ma6)
        G(mut b0, mut b4, mut b8, mut b12, mb2, mb6)
        G(mut a1, mut a5, mut a9, mut a13, ma3, ma10)
        G(mut b1, mut b5, mut b9, mut b13, mb3, mb10)
        G(mut a2, mut a6, mut a10, mut a14, ma7, ma0)
        G(mut b2, mut b6, mut b10, mut b14, mb7, mb0)
        G(mut a3, mut a7, mut a11, mut a15, ma4, ma13)
        G(mut b3, mut b7, mut b11, mut b15, mb4, mb13)
        G(mut a0, mut a5, mut a10, mut a15, ma1, ma11)
        G(mut b0, mut b5, mut b10, mut b15, mb1, mb11)
        G(mut a1, mut a6, mut a11, mut a12, ma12, ma5)
        G(mut b1, mut b6, mut b11, mut b12, mb12, mb5)
        G(mut a2, mut a7, mut a8, mut a13, ma9, ma14)
        G(mut b2, mut b7, mut b8, mut b13, mb9, mb14)
        G(mut a3, mut a4, mut a9, mut a14, ma15, ma8)
        G(mut b3, mut b4, mut b9, mut b14, mb15, mb8)

        // Round 2
        G(mut a0, mut a4, mut a8, mut a12, ma3, ma4)
        G(mut b0, mut b4, mut b8, mut b12, mb3, mb4)
        G(mut a1, mut a5, mut a9, mut a13, ma10, ma12)
        G(mut b1, mut b5, mut b9, mut b13, mb10, mb12)
        G(mut a2, mut a6, mut a10, mut a14, ma13, ma2)
        G(mut b2, mut b6, mut b10, mut b14, mb13, mb2)
        G(mut a3, mut a7, mut a11, mut a15, ma7, ma14)
        G(mut b3, mut b7, mut b11, mut b15, mb7, mb14)
        G(mut a0, mut a5, mut a10, mut a15, ma6, ma5)
        G(mut b0, mut b5, mut b10, mut b15, mb6, mb5)
        G(mut a1, mut a6, mut a11, mut a12, ma9, ma0)
        G(mut b1, mut b6, mut b11, mut b12, mb9, mb0)
        G(mut a2, mut a7, mut a8, mut a13, ma11, ma15)
        G(mut b2, mut b7, mut b8, mut b13, mb11, mb15)
        G(mut a3, mut a4, mut a9, mut a14, ma8, ma1)
        G(mut b3, mut b4, mut b9, mut b14, mb8, mb1)

        // Round 3
        G(mut a0, mut a4, mut a8, mut a12, ma10, ma7)
        G(mut b0, mut b4, mut b8, mut b12, mb10, mb7)
        G(mut a1, mut a5, mut a9, mut a13, ma12, ma9)
        G(mut b1, mut b5, mut b9, mut b13, mb12, mb9)
        G(mut a2, mut a6, mut a10, mut a14, ma14, ma3)
        G(mut b2, mut b6, mut b10, mut b14, mb14, mb3)
        G(mut a3, mut a7, mut a11, mut a15, ma13, ma15)
        G(mut b3, mut b7, mut b11, mut b15, mb13, mb15)
        G(mut a0, mut a5, mut a10, mut a15, ma4, ma0)
        G(mut b0, mut b5, mut b10, mut b15, mb4, mb0)
        G(mut a1, mut a6, mut a11, mut a12, ma11, ma2)
        G(mut b1, mut b6, mut b11, mut b12, mb11, mb2)
        G(mut a2, mut a7, mut a8, mut a13, ma5, ma8)
        G(mut b2, mut b7, mut b8, mut b13, mb5, mb8)
        G(mut a3, mut a4, mut a9, mut a14, ma1, ma6)
        G(mut b3, mut b4, mut b9, mut b14, mb1, mb6)

        // Round 4
        G(mut a0, mut a4, mut a8, mut a12, ma12, ma13)
        G(mut b0, mut b4, mut b8, mut b12, mb12, mb13)
        G(mut a1, mut a5, mut a9, mut a13, ma9, ma11)
        G(mut b1, mut b5, mut b9, mut b13, mb9, mb11)
        G(mut a2, mut a6, mut a10, mut a14, ma15, ma10)
        G(mut b2, mut b6, mut b10, mut b14, mb15, mb10)
        G(mut a3, mut a7, mut a11, mut a15, ma14, ma8)
        G(mut b3, mut b7, mut b11, mut b15, mb14, mb8)
        G(mut a0, mut a5, mut a10, mut a15, ma7, ma2)
        G(mut b0, mut b5, mut b10, mut b15, mb7, mb2)
        G(mut a1, mut a6, mut a11, mut a12, ma5, ma3)
        G(mut b1, mut b6, mut b11, mut b12, mb5, mb3)
        G(mut a2, mut a7, mut a8, mut a13, ma0, ma1)
        G(mut b2, mut b7, mut b8, mut b13, mb0, mb1)
        G(mut a3, mut a4, mut a9, mut a14, ma6, ma4)
        G(mut b3, mut b4, mut b9, mut b14, mb6, mb4)

        // Round 5
        G(mut a0, mut a4, mut a8, mut a12, ma9, ma14)
        G(mut b0, mut b4, mut b8, mut b12, mb9, mb14)
        G(mut a1, mut a5, mut a9, mut a13, ma11, ma5)
        G(mut b1, mut b5, mut b9, mut b13, mb11, mb5)
        G(mut a2, mut a6, mut a10, mut a14, ma8, ma12)
        G(mut b2, mut b6, mut b10, mut b14, mb8, mb12)
        G(mut a3, mut a7, mut a11, mut a15, ma15, ma1)
        G(mut b3, mut b7, mut b11, mut b15, mb15, mb1)
        G(mut a0, mut a5, mut a10, mut a15, ma13, ma3)
        G(mut b0, mut b5, mut b10, mut b15, mb13, mb3)
        G(mut a1, mut a6, mut a11, mut a12, ma0, ma10)
        G(mut b1, mut b6, mut b11, mut b12, mb0, mb10)
        G(mut a2, mut a7, mut a8, mut a13, ma2, ma6)
        G(mut b2, mut b7, mut b8, mut b13, mb2, mb6)
        G(mut a3, mut a4, mut a9, mut a14, ma4, ma7)
        G(mut b3, mut b4, mut b9, mut b14, mb4, mb7)

        // Round 6
        G(mut a0, mut a4, mut a8, mut a12, ma11, ma15)
        G(mut b0, mut b4, mut b8, mut b12, mb11, mb15)
        G(mut a1, mut a5, mut a9, mut a13, ma5, ma0)
        G(mut b1, mut b5, mut b9, mut b13, mb5, mb0)
        G(mut a2, mut a6, mut a10, mut a14, ma1, ma9)
        G(mut b2, mut b6, mut b10, mut b14, mb1, mb9)
        G(mut a3, mut a7, mut a11, mut a15, ma8, ma6)
        G(mut b3, mut b7, mut b11, mut b15, mb8, mb6)
        G(mut a0, mut a5, mut a10, mut a15, ma14, ma10)
        G(mut b0, mut b5, mut b10, mut b15, mb14, mb10)
        G(mut a1, mut a6, mut a11, mut a12, ma2, ma12)
        G(mut b1, mut b6, mut b11, mut b12, mb2, mb12)
        G(mut a2, mut a7, mut a8, mut a13, ma3, ma4)
        G(mut b2, mut b7, mut b8, mut b13, mb3, mb4)
        G(mut a3, mut a4, mut a9, mut a14, ma7, ma13)
        G(mut b3, mut b4, mut b9, mut b14, mb7, mb13)

        cva0 = a0 ^ a8
        cva1 = a1 ^ a9
        cva2 = a2 ^ a10
        cva3 = a3 ^ a11
        cva4 = a4 ^ a12
        cva5 = a5 ^ a13
        cva6 = a6 ^ a14
        cva7 = a7 ^ a15

        cvb0 = b0 ^ b8
        cvb1 = b1 ^ b9
        cvb2 = b2 ^ b10
        cvb3 = b3 ^ b11
        cvb4 = b4 ^ b12
        cvb5 = b5 ^ b13
        cvb6 = b6 ^ b14
        cvb7 = b7 ^ b15
    }

    return (
        left: [cva0, cva1, cva2, cva3, cva4, cva5, cva6, cva7],
        right: [cvb0, cvb1, cvb2, cvb3, cvb4, cvb5, cvb6, cvb7],
    )
}

CompressParent(left: &[8]u32, right: &[8]u32, flags: u32): [8]u32 {
    var s0 := Iv[0]
    var s1 := Iv[1]
    var s2 := Iv[2]
    var s3 := Iv[3]
    var s4 := Iv[4]
    var s5 := Iv[5]
    var s6 := Iv[6]
    var s7 := Iv[7]
    var s8 := Iv[0]
    var s9 := Iv[1]
    var s10 := Iv[2]
    var s11 := Iv[3]
    var s12: u32 = 0
    var s13: u32 = 0
    var s14: u32 = u32(BlockLen)
    var s15 := flags

    // Round 0
    G(mut s0, mut s4, mut s8, mut s12, left[0], left[1])
    G(mut s1, mut s5, mut s9, mut s13, left[2], left[3])
    G(mut s2, mut s6, mut s10, mut s14, left[4], left[5])
    G(mut s3, mut s7, mut s11, mut s15, left[6], left[7])
    G(mut s0, mut s5, mut s10, mut s15, right[0], right[1])
    G(mut s1, mut s6, mut s11, mut s12, right[2], right[3])
    G(mut s2, mut s7, mut s8, mut s13, right[4], right[5])
    G(mut s3, mut s4, mut s9, mut s14, right[6], right[7])

    // Round 1
    G(mut s0, mut s4, mut s8, mut s12, left[2], left[6])
    G(mut s1, mut s5, mut s9, mut s13, left[3], right[2])
    G(mut s2, mut s6, mut s10, mut s14, left[7], left[0])
    G(mut s3, mut s7, mut s11, mut s15, left[4], right[5])
    G(mut s0, mut s5, mut s10, mut s15, left[1], right[3])
    G(mut s1, mut s6, mut s11, mut s12, right[4], left[5])
    G(mut s2, mut s7, mut s8, mut s13, right[1], right[6])
    G(mut s3, mut s4, mut s9, mut s14, right[7], right[0])

    // Round 2
    G(mut s0, mut s4, mut s8, mut s12, left[3], left[4])
    G(mut s1, mut s5, mut s9, mut s13, right[2], right[4])
    G(mut s2, mut s6, mut s10, mut s14, right[5], left[2])
    G(mut s3, mut s7, mut s11, mut s15, left[7], right[6])
    G(mut s0, mut s5, mut s10, mut s15, left[6], left[5])
    G(mut s1, mut s6, mut s11, mut s12, right[1], left[0])
    G(mut s2, mut s7, mut s8, mut s13, right[3], right[7])
    G(mut s3, mut s4, mut s9, mut s14, right[0], left[1])

    // Round 3
    G(mut s0, mut s4, mut s8, mut s12, right[2], left[7])
    G(mut s1, mut s5, mut s9, mut s13, right[4], right[1])
    G(mut s2, mut s6, mut s10, mut s14, right[6], left[3])
    G(mut s3, mut s7, mut s11, mut s15, right[5], right[7])
    G(mut s0, mut s5, mut s10, mut s15, left[4], left[0])
    G(mut s1, mut s6, mut s11, mut s12, right[3], left[2])
    G(mut s2, mut s7, mut s8, mut s13, left[5], right[0])
    G(mut s3, mut s4, mut s9, mut s14, left[1], left[6])

    // Round 4
    G(mut s0, mut s4, mut s8, mut s12, right[4], right[5])
    G(mut s1, mut s5, mut s9, mut s13, right[1], right[3])
    G(mut s2, mut s6, mut s10, mut s14, right[7], right[2])
    G(mut s3, mut s7, mut s11, mut s15, right[6], right[0])
    G(mut s0, mut s5, mut s10, mut s15, left[7], left[2])
    G(mut s1, mut s6, mut s11, mut s12, left[5], left[3])
    G(mut s2, mut s7, mut s8, mut s13, left[0], left[1])
    G(mut s3, mut s4, mut s9, mut s14, left[6], left[4])

    // Round 5
    G(mut s0, mut s4, mut s8, mut s12, right[1], right[6])
    G(mut s1, mut s5, mut s9, mut s13, right[3], left[5])
    G(mut s2, mut s6, mut s10, mut s14, right[0], right[4])
    G(mut s3, mut s7, mut s11, mut s15, right[7], left[1])
    G(mut s0, mut s5, mut s10, mut s15, right[5], left[3])
    G(mut s1, mut s6, mut s11, mut s12, left[0], right[2])
    G(mut s2, mut s7, mut s8, mut s13, left[2], left[6])
    G(mut s3, mut s4, mut s9, mut s14, left[4], left[7])

    // Round 6
    G(mut s0, mut s4, mut s8, mut s12, right[3], right[7])
    G(mut s1, mut s5, mut s9, mut s13, left[5], left[0])
    G(mut s2, mut s6, mut s10, mut s14, left[1], right[1])
    G(mut s3, mut s7, mut s11, mut s15, right[0], left[6])
    G(mut s0, mut s5, mut s10, mut s15, right[6], right[2])
    G(mut s1, mut s6, mut s11, mut s12, left[2], right[4])
    G(mut s2, mut s7, mut s8, mut s13, left[3], left[4])
    G(mut s3, mut s4, mut s9, mut s14, left[7], right[5])

    return [
        s0 ^ s8, s1 ^ s9, s2 ^ s10, s3 ^ s11,
        s4 ^ s12, s5 ^ s13, s6 ^ s14, s7 ^ s15,
    ]
}

Compress2Parents(la: &[8]u32, ra: &[8]u32, lb: &[8]u32, rb: &[8]u32, flags: u32): (p0: [8]u32, p1: [8]u32) {
    var a0 := Iv[0]
    var a1 := Iv[1]
    var a2 := Iv[2]
    var a3 := Iv[3]
    var a4 := Iv[4]
    var a5 := Iv[5]
    var a6 := Iv[6]
    var a7 := Iv[7]
    var a8 := Iv[0]
    var a9 := Iv[1]
    var a10 := Iv[2]
    var a11 := Iv[3]
    var a12: u32 = 0
    var a13: u32 = 0
    var a14: u32 = u32(BlockLen)
    var a15 := flags

    var b0 := Iv[0]
    var b1 := Iv[1]
    var b2 := Iv[2]
    var b3 := Iv[3]
    var b4 := Iv[4]
    var b5 := Iv[5]
    var b6 := Iv[6]
    var b7 := Iv[7]
    var b8 := Iv[0]
    var b9 := Iv[1]
    var b10 := Iv[2]
    var b11 := Iv[3]
    var b12: u32 = 0
    var b13: u32 = 0
    var b14: u32 = u32(BlockLen)
    var b15 := flags

    // Round 0
    G(mut a0, mut a4, mut a8, mut a12, la[0], la[1])
    G(mut b0, mut b4, mut b8, mut b12, lb[0], lb[1])
    G(mut a1, mut a5, mut a9, mut a13, la[2], la[3])
    G(mut b1, mut b5, mut b9, mut b13, lb[2], lb[3])
    G(mut a2, mut a6, mut a10, mut a14, la[4], la[5])
    G(mut b2, mut b6, mut b10, mut b14, lb[4], lb[5])
    G(mut a3, mut a7, mut a11, mut a15, la[6], la[7])
    G(mut b3, mut b7, mut b11, mut b15, lb[6], lb[7])
    G(mut a0, mut a5, mut a10, mut a15, ra[0], ra[1])
    G(mut b0, mut b5, mut b10, mut b15, rb[0], rb[1])
    G(mut a1, mut a6, mut a11, mut a12, ra[2], ra[3])
    G(mut b1, mut b6, mut b11, mut b12, rb[2], rb[3])
    G(mut a2, mut a7, mut a8, mut a13, ra[4], ra[5])
    G(mut b2, mut b7, mut b8, mut b13, rb[4], rb[5])
    G(mut a3, mut a4, mut a9, mut a14, ra[6], ra[7])
    G(mut b3, mut b4, mut b9, mut b14, rb[6], rb[7])

    // Round 1
    G(mut a0, mut a4, mut a8, mut a12, la[2], la[6])
    G(mut b0, mut b4, mut b8, mut b12, lb[2], lb[6])
    G(mut a1, mut a5, mut a9, mut a13, la[3], ra[2])
    G(mut b1, mut b5, mut b9, mut b13, lb[3], rb[2])
    G(mut a2, mut a6, mut a10, mut a14, la[7], la[0])
    G(mut b2, mut b6, mut b10, mut b14, lb[7], lb[0])
    G(mut a3, mut a7, mut a11, mut a15, la[4], ra[5])
    G(mut b3, mut b7, mut b11, mut b15, lb[4], rb[5])
    G(mut a0, mut a5, mut a10, mut a15, la[1], ra[3])
    G(mut b0, mut b5, mut b10, mut b15, lb[1], rb[3])
    G(mut a1, mut a6, mut a11, mut a12, ra[4], la[5])
    G(mut b1, mut b6, mut b11, mut b12, rb[4], lb[5])
    G(mut a2, mut a7, mut a8, mut a13, ra[1], ra[6])
    G(mut b2, mut b7, mut b8, mut b13, rb[1], rb[6])
    G(mut a3, mut a4, mut a9, mut a14, ra[7], ra[0])
    G(mut b3, mut b4, mut b9, mut b14, rb[7], rb[0])

    // Round 2
    G(mut a0, mut a4, mut a8, mut a12, la[3], la[4])
    G(mut b0, mut b4, mut b8, mut b12, lb[3], lb[4])
    G(mut a1, mut a5, mut a9, mut a13, ra[2], ra[4])
    G(mut b1, mut b5, mut b9, mut b13, rb[2], rb[4])
    G(mut a2, mut a6, mut a10, mut a14, ra[5], la[2])
    G(mut b2, mut b6, mut b10, mut b14, rb[5], lb[2])
    G(mut a3, mut a7, mut a11, mut a15, la[7], ra[6])
    G(mut b3, mut b7, mut b11, mut b15, lb[7], rb[6])
    G(mut a0, mut a5, mut a10, mut a15, la[6], la[5])
    G(mut b0, mut b5, mut b10, mut b15, lb[6], lb[5])
    G(mut a1, mut a6, mut a11, mut a12, ra[1], la[0])
    G(mut b1, mut b6, mut b11, mut b12, rb[1], lb[0])
    G(mut a2, mut a7, mut a8, mut a13, ra[3], ra[7])
    G(mut b2, mut b7, mut b8, mut b13, rb[3], rb[7])
    G(mut a3, mut a4, mut a9, mut a14, ra[0], la[1])
    G(mut b3, mut b4, mut b9, mut b14, rb[0], lb[1])

    // Round 3
    G(mut a0, mut a4, mut a8, mut a12, ra[2], la[7])
    G(mut b0, mut b4, mut b8, mut b12, rb[2], lb[7])
    G(mut a1, mut a5, mut a9, mut a13, ra[4], ra[1])
    G(mut b1, mut b5, mut b9, mut b13, rb[4], rb[1])
    G(mut a2, mut a6, mut a10, mut a14, ra[6], la[3])
    G(mut b2, mut b6, mut b10, mut b14, rb[6], lb[3])
    G(mut a3, mut a7, mut a11, mut a15, ra[5], ra[7])
    G(mut b3, mut b7, mut b11, mut b15, rb[5], rb[7])
    G(mut a0, mut a5, mut a10, mut a15, la[4], la[0])
    G(mut b0, mut b5, mut b10, mut b15, lb[4], lb[0])
    G(mut a1, mut a6, mut a11, mut a12, ra[3], la[2])
    G(mut b1, mut b6, mut b11, mut b12, rb[3], lb[2])
    G(mut a2, mut a7, mut a8, mut a13, la[5], ra[0])
    G(mut b2, mut b7, mut b8, mut b13, lb[5], rb[0])
    G(mut a3, mut a4, mut a9, mut a14, la[1], la[6])
    G(mut b3, mut b4, mut b9, mut b14, lb[1], lb[6])

    // Round 4
    G(mut a0, mut a4, mut a8, mut a12, ra[4], ra[5])
    G(mut b0, mut b4, mut b8, mut b12, rb[4], rb[5])
    G(mut a1, mut a5, mut a9, mut a13, ra[1], ra[3])
    G(mut b1, mut b5, mut b9, mut b13, rb[1], rb[3])
    G(mut a2, mut a6, mut a10, mut a14, ra[7], ra[2])
    G(mut b2, mut b6, mut b10, mut b14, rb[7], rb[2])
    G(mut a3, mut a7, mut a11, mut a15, ra[6], ra[0])
    G(mut b3, mut b7, mut b11, mut b15, rb[6], rb[0])
    G(mut a0, mut a5, mut a10, mut a15, la[7], la[2])
    G(mut b0, mut b5, mut b10, mut b15, lb[7], lb[2])
    G(mut a1, mut a6, mut a11, mut a12, la[5], la[3])
    G(mut b1, mut b6, mut b11, mut b12, lb[5], lb[3])
    G(mut a2, mut a7, mut a8, mut a13, la[0], la[1])
    G(mut b2, mut b7, mut b8, mut b13, lb[0], lb[1])
    G(mut a3, mut a4, mut a9, mut a14, la[6], la[4])
    G(mut b3, mut b4, mut b9, mut b14, lb[6], lb[4])

    // Round 5
    G(mut a0, mut a4, mut a8, mut a12, ra[1], ra[6])
    G(mut b0, mut b4, mut b8, mut b12, rb[1], rb[6])
    G(mut a1, mut a5, mut a9, mut a13, ra[3], la[5])
    G(mut b1, mut b5, mut b9, mut b13, rb[3], lb[5])
    G(mut a2, mut a6, mut a10, mut a14, ra[0], ra[4])
    G(mut b2, mut b6, mut b10, mut b14, rb[0], rb[4])
    G(mut a3, mut a7, mut a11, mut a15, ra[7], la[1])
    G(mut b3, mut b7, mut b11, mut b15, rb[7], lb[1])
    G(mut a0, mut a5, mut a10, mut a15, ra[5], la[3])
    G(mut b0, mut b5, mut b10, mut b15, rb[5], lb[3])
    G(mut a1, mut a6, mut a11, mut a12, la[0], ra[2])
    G(mut b1, mut b6, mut b11, mut b12, lb[0], rb[2])
    G(mut a2, mut a7, mut a8, mut a13, la[2], la[6])
    G(mut b2, mut b7, mut b8, mut b13, lb[2], lb[6])
    G(mut a3, mut a4, mut a9, mut a14, la[4], la[7])
    G(mut b3, mut b4, mut b9, mut b14, lb[4], lb[7])

    // Round 6
    G(mut a0, mut a4, mut a8, mut a12, ra[3], ra[7])
    G(mut b0, mut b4, mut b8, mut b12, rb[3], rb[7])
    G(mut a1, mut a5, mut a9, mut a13, la[5], la[0])
    G(mut b1, mut b5, mut b9, mut b13, lb[5], lb[0])
    G(mut a2, mut a6, mut a10, mut a14, la[1], ra[1])
    G(mut b2, mut b6, mut b10, mut b14, lb[1], rb[1])
    G(mut a3, mut a7, mut a11, mut a15, ra[0], la[6])
    G(mut b3, mut b7, mut b11, mut b15, rb[0], lb[6])
    G(mut a0, mut a5, mut a10, mut a15, ra[6], ra[2])
    G(mut b0, mut b5, mut b10, mut b15, rb[6], rb[2])
    G(mut a1, mut a6, mut a11, mut a12, la[2], ra[4])
    G(mut b1, mut b6, mut b11, mut b12, lb[2], rb[4])
    G(mut a2, mut a7, mut a8, mut a13, la[3], la[4])
    G(mut b2, mut b7, mut b8, mut b13, lb[3], lb[4])
    G(mut a3, mut a4, mut a9, mut a14, la[7], ra[5])
    G(mut b3, mut b4, mut b9, mut b14, lb[7], rb[5])

    return (
        p0: [a0 ^ a8, a1 ^ a9, a2 ^ a10, a3 ^ a11, a4 ^ a12, a5 ^ a13, a6 ^ a14, a7 ^ a15],
        p1: [b0 ^ b8, b1 ^ b9, b2 ^ b10, b3 ^ b11, b4 ^ b12, b5 ^ b13, b6 ^ b14, b7 ^ b15],
    )
}

Blake3HashBuf(buf: []u8, out: mut [32]u8) {
    if buf.Len() < BufSize {
        return
    }
    var stack: [16][8]u32 = [[0; 8]; 16]
    var sp: int = 0

    for bi in 0..(NumChunks / 32) {
        c := bi * 32
        var lv: [32][8]u32 = [[0; 8]; 32]
        for pi in 0..16 {
            i := pi * 2
            base := (c + i) * ChunkLen
            pair := Hash2Chunks(buf[base..base + 2 * ChunkLen], Cast[u32](c + i))
            lv[i] = pair.left
            lv[i + 1] = pair.right
        }
        var nxt: [16][8]u32 = [[0; 8]; 16]
        for qi in 0..8 {
            i := qi * 4
            p := Compress2Parents(&lv[i], &lv[i + 1], &lv[i + 2], &lv[i + 3], Parent)
            nxt[qi * 2] = p.p0
            nxt[qi * 2 + 1] = p.p1
        }
        for qi in 0..4 {
            i := qi * 4
            p := Compress2Parents(&nxt[i], &nxt[i + 1], &nxt[i + 2], &nxt[i + 3], Parent)
            lv[qi * 2] = p.p0
            lv[qi * 2 + 1] = p.p1
        }
        for qi in 0..2 {
            i := qi * 4
            p := Compress2Parents(&lv[i], &lv[i + 1], &lv[i + 2], &lv[i + 3], Parent)
            nxt[qi * 2] = p.p0
            nxt[qi * 2 + 1] = p.p1
        }
        p := Compress2Parents(&nxt[0], &nxt[1], &nxt[2], &nxt[3], Parent)
        var cv := CompressParent(&p.p0, &p.p1, Parent)
        var total := bi + 1
        for (total & 1) == 0 {
            sp -= 1
            var flags: u32 = Parent
            if bi == (NumChunks / 32) - 1 && sp == 0 {
                flags |= Root
            }
            cv = CompressParent(&stack[sp], &cv, flags)
            total >>= 1
        }
        stack[sp] = cv
        sp += 1
    }

    root := stack[0]
    for i in 0..8 {
        w := root[i]
        out[i * 4 + 0] = Trunc[u8](w)
        out[i * 4 + 1] = Trunc[u8](w >> 8)
        out[i * 4 + 2] = Trunc[u8](w >> 16)
        out[i * 4 + 3] = Trunc[u8](w >> 24)
    }
}

Sort7(xs: mut [7]f64) {
    for i in 1..7 {
        key := xs[i]
        var j := i
        for j > 0 && xs[j - 1] > key {
            xs[j] = xs[j - 1]
            j -= 1
        }
        xs[j] = key
    }
}

export Main(sys: &System): OutOfMemory|WriteError!void {
    var buf := try sys.arena.BytesUninit(BufSize)
    for i in 0..BufSize {
        buf[i] = Trunc[u8](i % 251)
    }

    var out: [32]u8 = [0; 32]
    Blake3HashBuf(buf[..], mut out)

    var times: [7]f64 = [0.0; 7]
    for r in 0..7 {
        t0 := time.Now(sys.io)
        Blake3HashBuf(buf[..], mut out)
        took := time.Now(sys.io).Since(t0)
        times[r] = Cast[f64](took.Nanos()) / 1_000_000.0
    }
    Sort7(mut times)

    try sys.Print("HASH: ", ())
    for i in 0..32 {
        try sys.Print("{b:02x}", (b: out[i]))
    }
    try sys.Print("\nTIME_MS: {t:.4}\n", (t: times[3]))
}
