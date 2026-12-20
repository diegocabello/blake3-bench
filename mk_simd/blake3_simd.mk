import std.atomic
import std.mem
import std.simd
import std.time

type U32x4 = simd.Vec[u32, 4]
type U32x8 = simd.Vec[u32, 8]
type U16x16 = simd.Vec[u16, 16]
type U8x16 = simd.Vec[u8, 16]
type U8x32 = simd.Vec[u8, 32]

const ChunkLen: int = 1024
const BlockLen: int = 64
const NumChunks: int = 65536
const BufSize: int = NumChunks * ChunkLen

const TileChunks: int = 256
const NumTiles: int = NumChunks / TileChunks
const TileLevels: int = 6
const NumWorkers: int = 10

const ChunkStart: u32 = 1
const ChunkEnd: u32 = 2
const Parent: u32 = 4
const Root: u32 = 8

const Iv: [8]u32 = [
    0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A,
    0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19,
]

Rotr16(v: U32x8): U32x8 {
    w := v.Reinterpret[u16, 16]()
    return w.Shuffle(w, [1, 0, 3, 2, 5, 4, 7, 6, 9, 8, 11, 10, 13, 12, 15, 14]).Reinterpret[u32, 8]()
}

Rotr12(v: U32x8): U32x8 {
    return (v >> 12) | (v << 20)
}

Rotr8(v: U32x8): U32x8 {
    w := v.Reinterpret[u8, 32]()
    return w.Shuffle(w, [
        1, 2, 3, 0, 5, 6, 7, 4, 9, 10, 11, 8, 13, 14, 15, 12,
        17, 18, 19, 16, 21, 22, 23, 20, 25, 26, 27, 24, 29, 30, 31, 28,
    ]).Reinterpret[u32, 8]()
}

Rotr7(v: U32x8): U32x8 {
    return (v >> 7) | (v << 25)
}

HalfRound8(
    a0: mut U32x8, a1: mut U32x8, a2: mut U32x8, a3: mut U32x8,
    b0: mut U32x8, b1: mut U32x8, b2: mut U32x8, b3: mut U32x8,
    c0: mut U32x8, c1: mut U32x8, c2: mut U32x8, c3: mut U32x8,
    d0: mut U32x8, d1: mut U32x8, d2: mut U32x8, d3: mut U32x8,
    x0: U32x8, y0: U32x8, x1: U32x8, y1: U32x8,
    x2: U32x8, y2: U32x8, x3: U32x8, y3: U32x8,
) {
    *a0 = (*a0 +% *b0) +% x0
    *a1 = (*a1 +% *b1) +% x1
    *a2 = (*a2 +% *b2) +% x2
    *a3 = (*a3 +% *b3) +% x3

    *d0 = Rotr16(*d0 ^ *a0)
    *d1 = Rotr16(*d1 ^ *a1)
    *d2 = Rotr16(*d2 ^ *a2)
    *d3 = Rotr16(*d3 ^ *a3)

    *c0 = *c0 +% *d0
    *c1 = *c1 +% *d1
    *c2 = *c2 +% *d2
    *c3 = *c3 +% *d3

    *b0 = Rotr12(*b0 ^ *c0)
    *b1 = Rotr12(*b1 ^ *c1)
    *b2 = Rotr12(*b2 ^ *c2)
    *b3 = Rotr12(*b3 ^ *c3)

    *a0 = (*a0 +% *b0) +% y0
    *a1 = (*a1 +% *b1) +% y1
    *a2 = (*a2 +% *b2) +% y2
    *a3 = (*a3 +% *b3) +% y3

    *d0 = Rotr8(*d0 ^ *a0)
    *d1 = Rotr8(*d1 ^ *a1)
    *d2 = Rotr8(*d2 ^ *a2)
    *d3 = Rotr8(*d3 ^ *a3)

    *c0 = *c0 +% *d0
    *c1 = *c1 +% *d1
    *c2 = *c2 +% *d2
    *c3 = *c3 +% *d3

    *b0 = Rotr7(*b0 ^ *c0)
    *b1 = Rotr7(*b1 ^ *c1)
    *b2 = Rotr7(*b2 ^ *c2)
    *b3 = Rotr7(*b3 ^ *c3)
}

Transpose4x4(r0: U32x4, r1: U32x4, r2: U32x4, r3: U32x4): (c0: U32x4, c1: U32x4, c2: U32x4, c3: U32x4) {
    t0 := r0.InterleaveLo(r1).Reinterpret[u64, 2]()
    t1 := r0.InterleaveHi(r1).Reinterpret[u64, 2]()
    t2 := r2.InterleaveLo(r3).Reinterpret[u64, 2]()
    t3 := r2.InterleaveHi(r3).Reinterpret[u64, 2]()
    return (
        c0: t0.InterleaveLo(t2).Reinterpret[u32, 4](),
        c1: t0.InterleaveHi(t2).Reinterpret[u32, 4](),
        c2: t1.InterleaveLo(t3).Reinterpret[u32, 4](),
        c3: t1.InterleaveHi(t3).Reinterpret[u32, 4](),
    )
}

Join8(lo: U32x4, hi: U32x4): U32x8 {
    var tmp: [8]u32 = [0; 8]
    lo.CopyTo(mut tmp[..], 0)
    hi.CopyTo(mut tmp[..], 4)
    return U32x8.FromSlice(tmp[..], 0)
}

Lo4(v: U32x8): U32x4 {
    arr := v.ToArray()
    return U32x4.FromSlice(arr[..], 0)
}

Hi4(v: U32x8): U32x4 {
    arr := v.ToArray()
    return U32x4.FromSlice(arr[..], 4)
}

Hash8Chunks(blk8: []u8, counter_base: u32, out_cvs: mut []u32, out_off: int) {
    if blk8.Len() < 8 * ChunkLen || out_off < 0 || out_off + 64 > out_cvs.Len() {
        return
    }
    ch0 := blk8[0..ChunkLen]
    ch1 := blk8[ChunkLen..ChunkLen * 2]
    ch2 := blk8[ChunkLen * 2..ChunkLen * 3]
    ch3 := blk8[ChunkLen * 3..ChunkLen * 4]
    ch4 := blk8[ChunkLen * 4..ChunkLen * 5]
    ch5 := blk8[ChunkLen * 5..ChunkLen * 6]
    ch6 := blk8[ChunkLen * 6..ChunkLen * 7]
    ch7 := blk8[ChunkLen * 7..ChunkLen * 8]

    var cv0 := U32x8.Splat(Iv[0])
    var cv1 := U32x8.Splat(Iv[1])
    var cv2 := U32x8.Splat(Iv[2])
    var cv3 := U32x8.Splat(Iv[3])
    var cv4 := U32x8.Splat(Iv[4])
    var cv5 := U32x8.Splat(Iv[5])
    var cv6 := U32x8.Splat(Iv[6])
    var cv7 := U32x8.Splat(Iv[7])

    t0 := U32x8.FromArray([
        counter_base, counter_base +% 1, counter_base +% 2, counter_base +% 3,
        counter_base +% 4, counter_base +% 5, counter_base +% 6, counter_base +% 7,
    ])
    vblen := U32x8.Splat(u32(BlockLen))
    vz := U32x8.Zero()
    viv0 := U32x8.Splat(Iv[0])
    viv1 := U32x8.Splat(Iv[1])
    viv2 := U32x8.Splat(Iv[2])
    viv3 := U32x8.Splat(Iv[3])

    for b in 0..16 {
        off := b * BlockLen
        ta0 := Transpose4x4(
            U8x16.FromSlice(ch0, off + 0).Reinterpret[u32, 4](),
            U8x16.FromSlice(ch1, off + 0).Reinterpret[u32, 4](),
            U8x16.FromSlice(ch2, off + 0).Reinterpret[u32, 4](),
            U8x16.FromSlice(ch3, off + 0).Reinterpret[u32, 4](),
        )
        ta1 := Transpose4x4(
            U8x16.FromSlice(ch0, off + 16).Reinterpret[u32, 4](),
            U8x16.FromSlice(ch1, off + 16).Reinterpret[u32, 4](),
            U8x16.FromSlice(ch2, off + 16).Reinterpret[u32, 4](),
            U8x16.FromSlice(ch3, off + 16).Reinterpret[u32, 4](),
        )
        ta2 := Transpose4x4(
            U8x16.FromSlice(ch0, off + 32).Reinterpret[u32, 4](),
            U8x16.FromSlice(ch1, off + 32).Reinterpret[u32, 4](),
            U8x16.FromSlice(ch2, off + 32).Reinterpret[u32, 4](),
            U8x16.FromSlice(ch3, off + 32).Reinterpret[u32, 4](),
        )
        ta3 := Transpose4x4(
            U8x16.FromSlice(ch0, off + 48).Reinterpret[u32, 4](),
            U8x16.FromSlice(ch1, off + 48).Reinterpret[u32, 4](),
            U8x16.FromSlice(ch2, off + 48).Reinterpret[u32, 4](),
            U8x16.FromSlice(ch3, off + 48).Reinterpret[u32, 4](),
        )

        tb0 := Transpose4x4(
            U8x16.FromSlice(ch4, off + 0).Reinterpret[u32, 4](),
            U8x16.FromSlice(ch5, off + 0).Reinterpret[u32, 4](),
            U8x16.FromSlice(ch6, off + 0).Reinterpret[u32, 4](),
            U8x16.FromSlice(ch7, off + 0).Reinterpret[u32, 4](),
        )
        tb1 := Transpose4x4(
            U8x16.FromSlice(ch4, off + 16).Reinterpret[u32, 4](),
            U8x16.FromSlice(ch5, off + 16).Reinterpret[u32, 4](),
            U8x16.FromSlice(ch6, off + 16).Reinterpret[u32, 4](),
            U8x16.FromSlice(ch7, off + 16).Reinterpret[u32, 4](),
        )
        tb2 := Transpose4x4(
            U8x16.FromSlice(ch4, off + 32).Reinterpret[u32, 4](),
            U8x16.FromSlice(ch5, off + 32).Reinterpret[u32, 4](),
            U8x16.FromSlice(ch6, off + 32).Reinterpret[u32, 4](),
            U8x16.FromSlice(ch7, off + 32).Reinterpret[u32, 4](),
        )
        tb3 := Transpose4x4(
            U8x16.FromSlice(ch4, off + 48).Reinterpret[u32, 4](),
            U8x16.FromSlice(ch5, off + 48).Reinterpret[u32, 4](),
            U8x16.FromSlice(ch6, off + 48).Reinterpret[u32, 4](),
            U8x16.FromSlice(ch7, off + 48).Reinterpret[u32, 4](),
        )

        m0 := Join8(ta0.c0, tb0.c0)
        m1 := Join8(ta0.c1, tb0.c1)
        m2 := Join8(ta0.c2, tb0.c2)
        m3 := Join8(ta0.c3, tb0.c3)
        m4 := Join8(ta1.c0, tb1.c0)
        m5 := Join8(ta1.c1, tb1.c1)
        m6 := Join8(ta1.c2, tb1.c2)
        m7 := Join8(ta1.c3, tb1.c3)
        m8 := Join8(ta2.c0, tb2.c0)
        m9 := Join8(ta2.c1, tb2.c1)
        m10 := Join8(ta2.c2, tb2.c2)
        m11 := Join8(ta2.c3, tb2.c3)
        m12 := Join8(ta3.c0, tb3.c0)
        m13 := Join8(ta3.c1, tb3.c1)
        m14 := Join8(ta3.c2, tb3.c2)
        m15 := Join8(ta3.c3, tb3.c3)

        var fl: u32 = 0
        if b == 0 {
            fl = ChunkStart
        }
        if b == 15 {
            fl = ChunkEnd
        }

        var s0 := cv0
        var s1 := cv1
        var s2 := cv2
        var s3 := cv3
        var s4 := cv4
        var s5 := cv5
        var s6 := cv6
        var s7 := cv7
        var s8 := viv0
        var s9 := viv1
        var s10 := viv2
        var s11 := viv3
        var s12 := t0
        var s13 := vz
        var s14 := vblen
        var s15 := U32x8.Splat(fl)

        // Round 0
        HalfRound8(mut s0, mut s1, mut s2, mut s3, mut s4, mut s5, mut s6, mut s7, mut s8, mut s9, mut s10, mut s11, mut s12, mut s13, mut s14, mut s15, m0, m1, m2, m3, m4, m5, m6, m7)
        HalfRound8(mut s0, mut s1, mut s2, mut s3, mut s5, mut s6, mut s7, mut s4, mut s10, mut s11, mut s8, mut s9, mut s15, mut s12, mut s13, mut s14, m8, m9, m10, m11, m12, m13, m14, m15)

        // Round 1
        HalfRound8(mut s0, mut s1, mut s2, mut s3, mut s4, mut s5, mut s6, mut s7, mut s8, mut s9, mut s10, mut s11, mut s12, mut s13, mut s14, mut s15, m2, m6, m3, m10, m7, m0, m4, m13)
        HalfRound8(mut s0, mut s1, mut s2, mut s3, mut s5, mut s6, mut s7, mut s4, mut s10, mut s11, mut s8, mut s9, mut s15, mut s12, mut s13, mut s14, m1, m11, m12, m5, m9, m14, m15, m8)

        // Round 2
        HalfRound8(mut s0, mut s1, mut s2, mut s3, mut s4, mut s5, mut s6, mut s7, mut s8, mut s9, mut s10, mut s11, mut s12, mut s13, mut s14, mut s15, m3, m4, m10, m12, m13, m2, m7, m14)
        HalfRound8(mut s0, mut s1, mut s2, mut s3, mut s5, mut s6, mut s7, mut s4, mut s10, mut s11, mut s8, mut s9, mut s15, mut s12, mut s13, mut s14, m6, m5, m9, m0, m11, m15, m8, m1)

        // Round 3
        HalfRound8(mut s0, mut s1, mut s2, mut s3, mut s4, mut s5, mut s6, mut s7, mut s8, mut s9, mut s10, mut s11, mut s12, mut s13, mut s14, mut s15, m10, m7, m12, m9, m14, m3, m13, m15)
        HalfRound8(mut s0, mut s1, mut s2, mut s3, mut s5, mut s6, mut s7, mut s4, mut s10, mut s11, mut s8, mut s9, mut s15, mut s12, mut s13, mut s14, m4, m0, m11, m2, m5, m8, m1, m6)

        // Round 4
        HalfRound8(mut s0, mut s1, mut s2, mut s3, mut s4, mut s5, mut s6, mut s7, mut s8, mut s9, mut s10, mut s11, mut s12, mut s13, mut s14, mut s15, m12, m13, m9, m11, m15, m10, m14, m8)
        HalfRound8(mut s0, mut s1, mut s2, mut s3, mut s5, mut s6, mut s7, mut s4, mut s10, mut s11, mut s8, mut s9, mut s15, mut s12, mut s13, mut s14, m7, m2, m5, m3, m0, m1, m6, m4)

        // Round 5
        HalfRound8(mut s0, mut s1, mut s2, mut s3, mut s4, mut s5, mut s6, mut s7, mut s8, mut s9, mut s10, mut s11, mut s12, mut s13, mut s14, mut s15, m9, m14, m11, m5, m8, m12, m15, m1)
        HalfRound8(mut s0, mut s1, mut s2, mut s3, mut s5, mut s6, mut s7, mut s4, mut s10, mut s11, mut s8, mut s9, mut s15, mut s12, mut s13, mut s14, m13, m3, m0, m10, m2, m6, m4, m7)

        // Round 6
        HalfRound8(mut s0, mut s1, mut s2, mut s3, mut s4, mut s5, mut s6, mut s7, mut s8, mut s9, mut s10, mut s11, mut s12, mut s13, mut s14, mut s15, m11, m15, m5, m0, m1, m9, m8, m6)
        HalfRound8(mut s0, mut s1, mut s2, mut s3, mut s5, mut s6, mut s7, mut s4, mut s10, mut s11, mut s8, mut s9, mut s15, mut s12, mut s13, mut s14, m14, m10, m2, m12, m3, m4, m7, m13)

        cv0 = s0 ^ s8
        cv1 = s1 ^ s9
        cv2 = s2 ^ s10
        cv3 = s3 ^ s11
        cv4 = s4 ^ s12
        cv5 = s5 ^ s13
        cv6 = s6 ^ s14
        cv7 = s7 ^ s15
    }

    lo_a := Transpose4x4(Lo4(cv0), Lo4(cv1), Lo4(cv2), Lo4(cv3))
    hi_a := Transpose4x4(Lo4(cv4), Lo4(cv5), Lo4(cv6), Lo4(cv7))
    lo_a.c0.CopyTo(out_cvs, out_off + 0)
    hi_a.c0.CopyTo(out_cvs, out_off + 4)
    lo_a.c1.CopyTo(out_cvs, out_off + 8)
    hi_a.c1.CopyTo(out_cvs, out_off + 12)
    lo_a.c2.CopyTo(out_cvs, out_off + 16)
    hi_a.c2.CopyTo(out_cvs, out_off + 20)
    lo_a.c3.CopyTo(out_cvs, out_off + 24)
    hi_a.c3.CopyTo(out_cvs, out_off + 28)

    lo_b := Transpose4x4(Hi4(cv0), Hi4(cv1), Hi4(cv2), Hi4(cv3))
    hi_b := Transpose4x4(Hi4(cv4), Hi4(cv5), Hi4(cv6), Hi4(cv7))
    lo_b.c0.CopyTo(out_cvs, out_off + 32)
    hi_b.c0.CopyTo(out_cvs, out_off + 36)
    lo_b.c1.CopyTo(out_cvs, out_off + 40)
    hi_b.c1.CopyTo(out_cvs, out_off + 44)
    lo_b.c2.CopyTo(out_cvs, out_off + 48)
    hi_b.c2.CopyTo(out_cvs, out_off + 52)
    lo_b.c3.CopyTo(out_cvs, out_off + 56)
    hi_b.c3.CopyTo(out_cvs, out_off + 60)
}

Compress8Parents(buf: mut []u32, src_off: int, dst_off: int, flags: u32) {
    if src_off < 0 || src_off + 128 > buf.Len() || dst_off < 0 || dst_off + 64 > buf.Len() {
        return
    }
    src := buf[src_off..src_off + 128]
    ta0 := Transpose4x4(U32x4.FromSlice(src, 0), U32x4.FromSlice(src, 16), U32x4.FromSlice(src, 32), U32x4.FromSlice(src, 48))
    ta1 := Transpose4x4(U32x4.FromSlice(src, 4), U32x4.FromSlice(src, 20), U32x4.FromSlice(src, 36), U32x4.FromSlice(src, 52))
    ta2 := Transpose4x4(U32x4.FromSlice(src, 8), U32x4.FromSlice(src, 24), U32x4.FromSlice(src, 40), U32x4.FromSlice(src, 56))
    ta3 := Transpose4x4(U32x4.FromSlice(src, 12), U32x4.FromSlice(src, 28), U32x4.FromSlice(src, 44), U32x4.FromSlice(src, 60))
    tb0 := Transpose4x4(U32x4.FromSlice(src, 64), U32x4.FromSlice(src, 80), U32x4.FromSlice(src, 96), U32x4.FromSlice(src, 112))
    tb1 := Transpose4x4(U32x4.FromSlice(src, 68), U32x4.FromSlice(src, 84), U32x4.FromSlice(src, 100), U32x4.FromSlice(src, 116))
    tb2 := Transpose4x4(U32x4.FromSlice(src, 72), U32x4.FromSlice(src, 88), U32x4.FromSlice(src, 104), U32x4.FromSlice(src, 120))
    tb3 := Transpose4x4(U32x4.FromSlice(src, 76), U32x4.FromSlice(src, 92), U32x4.FromSlice(src, 108), U32x4.FromSlice(src, 124))

    m0 := Join8(ta0.c0, tb0.c0)
    m1 := Join8(ta0.c1, tb0.c1)
    m2 := Join8(ta0.c2, tb0.c2)
    m3 := Join8(ta0.c3, tb0.c3)
    m4 := Join8(ta1.c0, tb1.c0)
    m5 := Join8(ta1.c1, tb1.c1)
    m6 := Join8(ta1.c2, tb1.c2)
    m7 := Join8(ta1.c3, tb1.c3)
    m8 := Join8(ta2.c0, tb2.c0)
    m9 := Join8(ta2.c1, tb2.c1)
    m10 := Join8(ta2.c2, tb2.c2)
    m11 := Join8(ta2.c3, tb2.c3)
    m12 := Join8(ta3.c0, tb3.c0)
    m13 := Join8(ta3.c1, tb3.c1)
    m14 := Join8(ta3.c2, tb3.c2)
    m15 := Join8(ta3.c3, tb3.c3)

    var s0 := U32x8.Splat(Iv[0])
    var s1 := U32x8.Splat(Iv[1])
    var s2 := U32x8.Splat(Iv[2])
    var s3 := U32x8.Splat(Iv[3])
    var s4 := U32x8.Splat(Iv[4])
    var s5 := U32x8.Splat(Iv[5])
    var s6 := U32x8.Splat(Iv[6])
    var s7 := U32x8.Splat(Iv[7])
    var s8 := s0
    var s9 := s1
    var s10 := s2
    var s11 := s3
    var s12 := U32x8.Zero()
    var s13 := s12
    var s14 := U32x8.Splat(u32(BlockLen))
    var s15 := U32x8.Splat(flags)

    // Round 0
    HalfRound8(mut s0, mut s1, mut s2, mut s3, mut s4, mut s5, mut s6, mut s7, mut s8, mut s9, mut s10, mut s11, mut s12, mut s13, mut s14, mut s15, m0, m1, m2, m3, m4, m5, m6, m7)
    HalfRound8(mut s0, mut s1, mut s2, mut s3, mut s5, mut s6, mut s7, mut s4, mut s10, mut s11, mut s8, mut s9, mut s15, mut s12, mut s13, mut s14, m8, m9, m10, m11, m12, m13, m14, m15)
    // Round 1
    HalfRound8(mut s0, mut s1, mut s2, mut s3, mut s4, mut s5, mut s6, mut s7, mut s8, mut s9, mut s10, mut s11, mut s12, mut s13, mut s14, mut s15, m2, m6, m3, m10, m7, m0, m4, m13)
    HalfRound8(mut s0, mut s1, mut s2, mut s3, mut s5, mut s6, mut s7, mut s4, mut s10, mut s11, mut s8, mut s9, mut s15, mut s12, mut s13, mut s14, m1, m11, m12, m5, m9, m14, m15, m8)
    // Round 2
    HalfRound8(mut s0, mut s1, mut s2, mut s3, mut s4, mut s5, mut s6, mut s7, mut s8, mut s9, mut s10, mut s11, mut s12, mut s13, mut s14, mut s15, m3, m4, m10, m12, m13, m2, m7, m14)
    HalfRound8(mut s0, mut s1, mut s2, mut s3, mut s5, mut s6, mut s7, mut s4, mut s10, mut s11, mut s8, mut s9, mut s15, mut s12, mut s13, mut s14, m6, m5, m9, m0, m11, m15, m8, m1)
    // Round 3
    HalfRound8(mut s0, mut s1, mut s2, mut s3, mut s4, mut s5, mut s6, mut s7, mut s8, mut s9, mut s10, mut s11, mut s12, mut s13, mut s14, mut s15, m10, m7, m12, m9, m14, m3, m13, m15)
    HalfRound8(mut s0, mut s1, mut s2, mut s3, mut s5, mut s6, mut s7, mut s4, mut s10, mut s11, mut s8, mut s9, mut s15, mut s12, mut s13, mut s14, m4, m0, m11, m2, m5, m8, m1, m6)
    // Round 4
    HalfRound8(mut s0, mut s1, mut s2, mut s3, mut s4, mut s5, mut s6, mut s7, mut s8, mut s9, mut s10, mut s11, mut s12, mut s13, mut s14, mut s15, m12, m13, m9, m11, m15, m10, m14, m8)
    HalfRound8(mut s0, mut s1, mut s2, mut s3, mut s5, mut s6, mut s7, mut s4, mut s10, mut s11, mut s8, mut s9, mut s15, mut s12, mut s13, mut s14, m7, m2, m5, m3, m0, m1, m6, m4)
    // Round 5
    HalfRound8(mut s0, mut s1, mut s2, mut s3, mut s4, mut s5, mut s6, mut s7, mut s8, mut s9, mut s10, mut s11, mut s12, mut s13, mut s14, mut s15, m9, m14, m11, m5, m8, m12, m15, m1)
    HalfRound8(mut s0, mut s1, mut s2, mut s3, mut s5, mut s6, mut s7, mut s4, mut s10, mut s11, mut s8, mut s9, mut s15, mut s12, mut s13, mut s14, m13, m3, m0, m10, m2, m6, m4, m7)
    // Round 6
    HalfRound8(mut s0, mut s1, mut s2, mut s3, mut s4, mut s5, mut s6, mut s7, mut s8, mut s9, mut s10, mut s11, mut s12, mut s13, mut s14, mut s15, m11, m15, m5, m0, m1, m9, m8, m6)
    HalfRound8(mut s0, mut s1, mut s2, mut s3, mut s5, mut s6, mut s7, mut s4, mut s10, mut s11, mut s8, mut s9, mut s15, mut s12, mut s13, mut s14, m14, m10, m2, m12, m3, m4, m7, m13)

    o0 := s0 ^ s8
    o1 := s1 ^ s9
    o2 := s2 ^ s10
    o3 := s3 ^ s11
    o4 := s4 ^ s12
    o5 := s5 ^ s13
    o6 := s6 ^ s14
    o7 := s7 ^ s15

    lo_a := Transpose4x4(Lo4(o0), Lo4(o1), Lo4(o2), Lo4(o3))
    hi_a := Transpose4x4(Lo4(o4), Lo4(o5), Lo4(o6), Lo4(o7))
    lo_a.c0.CopyTo(buf, dst_off + 0)
    hi_a.c0.CopyTo(buf, dst_off + 4)
    lo_a.c1.CopyTo(buf, dst_off + 8)
    hi_a.c1.CopyTo(buf, dst_off + 12)
    lo_a.c2.CopyTo(buf, dst_off + 16)
    hi_a.c2.CopyTo(buf, dst_off + 20)
    lo_a.c3.CopyTo(buf, dst_off + 24)
    hi_a.c3.CopyTo(buf, dst_off + 28)

    lo_b := Transpose4x4(Hi4(o0), Hi4(o1), Hi4(o2), Hi4(o3))
    hi_b := Transpose4x4(Hi4(o4), Hi4(o5), Hi4(o6), Hi4(o7))
    lo_b.c0.CopyTo(buf, dst_off + 32)
    hi_b.c0.CopyTo(buf, dst_off + 36)
    lo_b.c1.CopyTo(buf, dst_off + 40)
    hi_b.c1.CopyTo(buf, dst_off + 44)
    lo_b.c2.CopyTo(buf, dst_off + 48)
    hi_b.c2.CopyTo(buf, dst_off + 52)
    lo_b.c3.CopyTo(buf, dst_off + 56)
    hi_b.c3.CopyTo(buf, dst_off + 60)
}

Rotr32(x: u32, n: u32): u32 {
    return (x >> n) | (x << (32 - n))
}

GScalar(s: mut [16]u32, a: int, b: int, c: int, d: int, mx: u32, my: u32) {
    s[a] = s[a] +% s[b] +% mx
    s[d] = Rotr32(s[d] ^ s[a], 16)
    s[c] = s[c] +% s[d]
    s[b] = Rotr32(s[b] ^ s[c], 12)
    s[a] = s[a] +% s[b] +% my
    s[d] = Rotr32(s[d] ^ s[a], 8)
    s[c] = s[c] +% s[d]
    s[b] = Rotr32(s[b] ^ s[c], 7)
}

RoundScalar(s: mut [16]u32, m: &[16]u32) {
    GScalar(s, 0, 4, 8, 12, m[0], m[1])
    GScalar(s, 1, 5, 9, 13, m[2], m[3])
    GScalar(s, 2, 6, 10, 14, m[4], m[5])
    GScalar(s, 3, 7, 11, 15, m[6], m[7])
    GScalar(s, 0, 5, 10, 15, m[8], m[9])
    GScalar(s, 1, 6, 11, 12, m[10], m[11])
    GScalar(s, 2, 7, 8, 13, m[12], m[13])
    GScalar(s, 3, 4, 9, 14, m[14], m[15])
}

PermuteScalar(m: mut [16]u32) {
    t: [16]u32 = [
        m[2], m[6], m[3], m[10],
        m[7], m[0], m[4], m[13],
        m[1], m[11], m[12], m[5],
        m[9], m[14], m[15], m[8],
    ]
    *m = t
}

CompressParent(block_words: &[16]u32, flags: u32): [8]u32 {
    var s: [16]u32 = [
        Iv[0], Iv[1], Iv[2], Iv[3], Iv[4], Iv[5], Iv[6], Iv[7],
        Iv[0], Iv[1], Iv[2], Iv[3], 0, 0, u32(BlockLen), flags,
    ]
    var m: [16]u32 = *block_words

    RoundScalar(mut s, &m)
    PermuteScalar(mut m)
    RoundScalar(mut s, &m)
    PermuteScalar(mut m)
    RoundScalar(mut s, &m)
    PermuteScalar(mut m)
    RoundScalar(mut s, &m)
    PermuteScalar(mut m)
    RoundScalar(mut s, &m)
    PermuteScalar(mut m)
    RoundScalar(mut s, &m)
    PermuteScalar(mut m)
    RoundScalar(mut s, &m)

    return [
        s[0] ^ s[8], s[1] ^ s[9], s[2] ^ s[10], s[3] ^ s[11],
        s[4] ^ s[12], s[5] ^ s[13], s[6] ^ s[14], s[7] ^ s[15],
    ]
}

struct PoolState {
    epoch: atomic.Atomic[u32]
    pad0: [124]u8
    next_tile: atomic.Atomic[i64]
    pad1: [120]u8
    done: atomic.Atomic[u32]
    pad2: [124]u8
    stop: atomic.AtomicBool
    pad3: [127]u8
    tile_cvs: [NumTiles * 8]atomic.Atomic[u32]
}

HashTile(buf: []u8, tile_idx: int, tile_cvs: &[NumTiles * 8]atomic.Atomic[u32]) {
    var levels: [TileLevels * 128]u32 = [0; TileLevels * 128]
    var counts: [TileLevels]int = [0; TileLevels]

    chunk_base := tile_idx * TileChunks
    for ci in 0..(TileChunks / 8) {
        c := chunk_base + ci * 8
        base := c * ChunkLen
        Hash8Chunks(buf[base..base + 8 * ChunkLen], Cast[u32](c), mut levels[..], counts[0] * 8)
        counts[0] += 8

        var lvl := 0
        for lvl < TileLevels - 1 && counts[lvl] == 16 {
            Compress8Parents(mut levels[..], lvl * 128, (lvl + 1) * 128 + counts[lvl + 1] * 8, Parent)
            counts[lvl] = 0
            counts[lvl + 1] += 8
            lvl += 1
        }
    }

    var cur: [64]u32 = [0; 64]
    top_off := (TileLevels - 1) * 128
    for i in 0..64 {
        cur[i] = levels[top_off + i]
    }
    var count := 8
    for count > 1 {
        next := count / 2
        for i in 0..next {
            var words: [16]u32 = [0; 16]
            for j in 0..16 {
                words[j] = cur[i * 16 + j]
            }
            cv := CompressParent(&words, Parent)
            for j in 0..8 {
                cur[i * 8 + j] = cv[j]
            }
        }
        count = next
    }

    dst_base := tile_idx * 8
    for j in 0..8 {
        tile_cvs[dst_base + j].Store(cur[j], atomic.Relaxed)
    }
}

DrainTiles(buf: []u8, st: &PoolState) {
    for {
        t := Cast[int](st.next_tile.FetchAdd(1, atomic.Relaxed))
        if t >= NumTiles {
            return
        }
        HashTile(buf, t, &st.tile_cvs)
    }
}

TileWorker(io: Io, buf: []u8, st: &PoolState) {
    var my_epoch: u32 = 0
    want := u32(NumWorkers - 1)
    for {
        var cur := st.epoch.Load(atomic.Acquire)
        var spins := 0
        for cur == my_epoch {
            if spins < 4000 {
                atomic.Pause()
                spins += 1
            } else {
                st.epoch.Wait(io, my_epoch) else {
                    return
                }
                spins = 0
            }
            cur = st.epoch.Load(atomic.Acquire)
        }
        if st.stop.Load() {
            return
        }
        my_epoch = cur
        DrainTiles(buf, st)
        if st.done.FetchAdd(1, atomic.AcqRel) +% 1 == want {
            st.done.Wake(false)
        }
    }
}

Blake3SimdMt(io: Io, buf: []u8, st: &PoolState, out: mut [32]u8) {
    if buf.Len() < BufSize {
        return
    }
    st.next_tile.Store(0, atomic.Relaxed)
    st.done.Store(0, atomic.Relaxed)
    _ = st.epoch.FetchAdd(1, atomic.Release)
    st.epoch.Wake(true)

    DrainTiles(buf, st)

    want := u32(NumWorkers - 1)
    var done_cur := st.done.Load(atomic.Acquire)
    var spins := 0
    for done_cur < want {
        if spins < 4000 {
            atomic.Pause()
            spins += 1
        } else {
            st.done.Wait(io, done_cur) else {
                return
            }
            spins = 0
        }
        done_cur = st.done.Load(atomic.Acquire)
    }

    var cur: [NumTiles * 8]u32 = [0; NumTiles * 8]
    for i in 0..(NumTiles * 8) {
        cur[i] = st.tile_cvs[i].Load(atomic.Relaxed)
    }

    var count := NumTiles
    for count > 8 {
        next := count / 2
        for i in 0..(next / 8) {
            Compress8Parents(mut cur[..], i * 128, i * 64, Parent)
        }
        count = next
    }

    for count > 1 {
        next := count / 2
        var flags: u32 = Parent
        if next == 1 {
            flags |= Root
        }
        for i in 0..next {
            var words: [16]u32 = [0; 16]
            for j in 0..16 {
                words[j] = cur[i * 16 + j]
            }
            cv := CompressParent(&words, flags)
            for j in 0..8 {
                cur[i * 8 + j] = cv[j]
            }
        }
        count = next
    }

    for i in 0..8 {
        w := cur[i]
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

    st := PoolState(
        epoch: atomic.Atomic[u32].New(0),
        pad0: [0; 124],
        next_tile: atomic.Atomic[i64].New(i64(NumTiles)),
        pad1: [0; 120],
        done: atomic.Atomic[u32].New(0),
        pad2: [0; 124],
        stop: atomic.AtomicBool.New(false),
        pad3: [0; 127],
        tile_cvs: mem.Zeroed[[NumTiles * 8]atomic.Atomic[u32]](),
    )

    var out: [32]u8 = [0; 32]
    var times: [7]f64 = [0.0; 7]

    scope s := sys.io.Scope() {
        for _ in 0..(NumWorkers - 1) {
            s.go TileWorker(sys.io, buf[..], &st)
        }

        // Warmup (ensures all carriers are active and hot)
        Blake3SimdMt(sys.io, buf[..], &st, mut out)
        Blake3SimdMt(sys.io, buf[..], &st, mut out)

        for r in 0..7 {
            t0 := time.Now(sys.io)
            Blake3SimdMt(sys.io, buf[..], &st, mut out)
            took := time.Now(sys.io).Since(t0)
            times[r] = Cast[f64](took.Nanos()) / 1_000_000.0
        }

        st.stop.Store(true)
        _ = st.epoch.FetchAdd(1, atomic.Release)
        st.epoch.Wake(true)
    }
    Sort7(mut times)

    try sys.Print("HASH: ", ())
    for i in 0..32 {
        try sys.Print("{b:02x}", (b: out[i]))
    }
    try sys.Print("\nTIME_MS: {t:.4}\n", (t: times[3]))
}
