use std::convert::TryInto;
use std::time::Instant;

const CHUNK_LEN: usize = 1024;
const BLOCK_LEN: usize = 64;
const NUM_CHUNKS: usize = 65536;
const BUF_SIZE: usize = NUM_CHUNKS * CHUNK_LEN;

const CHUNK_START: u32 = 1 << 0;
const CHUNK_END: u32 = 1 << 1;
const PARENT: u32 = 1 << 2;
const ROOT: u32 = 1 << 3;

const IV: [u32; 8] = [
    0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A,
    0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19,
];

macro_rules! g {
    ($a:ident, $b:ident, $c:ident, $d:ident, $mx:expr, $my:expr) => {
        $a = $a.wrapping_add($mx).wrapping_add($b);
        $d = ($d ^ $a).rotate_right(16);
        $c = $c.wrapping_add($d);
        $b = ($b ^ $c).rotate_right(12);
        $a = $a.wrapping_add($my).wrapping_add($b);
        $d = ($d ^ $a).rotate_right(8);
        $c = $c.wrapping_add($d);
        $b = ($b ^ $c).rotate_right(7);
    };
}

macro_rules! half_col {
    ($v0:ident,$v1:ident,$v2:ident,$v3:ident,
     $v4:ident,$v5:ident,$v6:ident,$v7:ident,
     $v8:ident,$v9:ident,$v10:ident,$v11:ident,
     $v12:ident,$v13:ident,$v14:ident,$v15:ident,
     $m:ident, $i0:expr,$i1:expr,$i2:expr,$i3:expr,$i4:expr,$i5:expr,$i6:expr,$i7:expr) => {
        g!($v0, $v4, $v8,  $v12, $m[$i0], $m[$i1]);
        g!($v1, $v5, $v9,  $v13, $m[$i2], $m[$i3]);
        g!($v2, $v6, $v10, $v14, $m[$i4], $m[$i5]);
        g!($v3, $v7, $v11, $v15, $m[$i6], $m[$i7]);
    };
}

macro_rules! half_diag {
    ($v0:ident,$v1:ident,$v2:ident,$v3:ident,
     $v4:ident,$v5:ident,$v6:ident,$v7:ident,
     $v8:ident,$v9:ident,$v10:ident,$v11:ident,
     $v12:ident,$v13:ident,$v14:ident,$v15:ident,
     $m:ident, $i8:expr,$i9:expr,$i10:expr,$i11:expr,$i12:expr,$i13:expr,$i14:expr,$i15:expr) => {
        g!($v0, $v5, $v10, $v15, $m[$i8],  $m[$i9]);
        g!($v1, $v6, $v11, $v12, $m[$i10], $m[$i11]);
        g!($v2, $v7, $v8,  $v13, $m[$i12], $m[$i13]);
        g!($v3, $v4, $v9,  $v14, $m[$i14], $m[$i15]);
    };
}

#[inline(always)]
fn load_words16(block: &[u8; 64]) -> [u32; 16] {
    [
        u32::from_le_bytes(block[ 0.. 4].try_into().unwrap()),
        u32::from_le_bytes(block[ 4.. 8].try_into().unwrap()),
        u32::from_le_bytes(block[ 8..12].try_into().unwrap()),
        u32::from_le_bytes(block[12..16].try_into().unwrap()),
        u32::from_le_bytes(block[16..20].try_into().unwrap()),
        u32::from_le_bytes(block[20..24].try_into().unwrap()),
        u32::from_le_bytes(block[24..28].try_into().unwrap()),
        u32::from_le_bytes(block[28..32].try_into().unwrap()),
        u32::from_le_bytes(block[32..36].try_into().unwrap()),
        u32::from_le_bytes(block[36..40].try_into().unwrap()),
        u32::from_le_bytes(block[40..44].try_into().unwrap()),
        u32::from_le_bytes(block[44..48].try_into().unwrap()),
        u32::from_le_bytes(block[48..52].try_into().unwrap()),
        u32::from_le_bytes(block[52..56].try_into().unwrap()),
        u32::from_le_bytes(block[56..60].try_into().unwrap()),
        u32::from_le_bytes(block[60..64].try_into().unwrap()),
    ]
}

#[inline(always)]
fn compress2(
    cva: [u32; 8], cvb: [u32; 8],
    ma: &[u32; 16], mb: &[u32; 16],
    ct0: u64, ct1: u64, flags: u32,
) -> ([u32; 8], [u32; 8]) {
    let (mut a0, mut a1, mut a2, mut a3) = (cva[0], cva[1], cva[2], cva[3]);
    let (mut a4, mut a5, mut a6, mut a7) = (cva[4], cva[5], cva[6], cva[7]);
    let (mut a8, mut a9, mut a10, mut a11) = (IV[0], IV[1], IV[2], IV[3]);
    let (mut a12, mut a13, mut a14, mut a15) = (ct0 as u32, (ct0 >> 32) as u32, BLOCK_LEN as u32, flags);

    let (mut b0, mut b1, mut b2, mut b3) = (cvb[0], cvb[1], cvb[2], cvb[3]);
    let (mut b4, mut b5, mut b6, mut b7) = (cvb[4], cvb[5], cvb[6], cvb[7]);
    let (mut b8, mut b9, mut b10, mut b11) = (IV[0], IV[1], IV[2], IV[3]);
    let (mut b12, mut b13, mut b14, mut b15) = (ct1 as u32, (ct1 >> 32) as u32, BLOCK_LEN as u32, flags);

    macro_rules! round2 {
        ($i0:expr,$i1:expr,$i2:expr,$i3:expr,$i4:expr,$i5:expr,$i6:expr,$i7:expr,
         $i8:expr,$i9:expr,$i10:expr,$i11:expr,$i12:expr,$i13:expr,$i14:expr,$i15:expr) => {
            half_col!(a0,a1,a2,a3,a4,a5,a6,a7,a8,a9,a10,a11,a12,a13,a14,a15, ma, $i0,$i1,$i2,$i3,$i4,$i5,$i6,$i7);
            half_col!(b0,b1,b2,b3,b4,b5,b6,b7,b8,b9,b10,b11,b12,b13,b14,b15, mb, $i0,$i1,$i2,$i3,$i4,$i5,$i6,$i7);
            half_diag!(a0,a1,a2,a3,a4,a5,a6,a7,a8,a9,a10,a11,a12,a13,a14,a15, ma, $i8,$i9,$i10,$i11,$i12,$i13,$i14,$i15);
            half_diag!(b0,b1,b2,b3,b4,b5,b6,b7,b8,b9,b10,b11,b12,b13,b14,b15, mb, $i8,$i9,$i10,$i11,$i12,$i13,$i14,$i15);
            unsafe {
                core::arch::asm!("/* {0:w} {1:w} */", inout(reg) a0, in(reg) b0, options(nomem, nostack, preserves_flags));
                core::arch::asm!("/* {0:w} {1:w} */", inout(reg) b0, in(reg) a0, options(nomem, nostack, preserves_flags));
            }
        };
    }

    round2!( 0,  1,  2,  3,  4,  5,  6,  7,  8,  9, 10, 11, 12, 13, 14, 15);
    round2!( 2,  6,  3, 10,  7,  0,  4, 13,  1, 11, 12,  5,  9, 14, 15,  8);
    round2!( 3,  4, 10, 12, 13,  2,  7, 14,  6,  5,  9,  0, 11, 15,  8,  1);
    round2!(10,  7, 12,  9, 14,  3, 13, 15,  4,  0, 11,  2,  5,  8,  1,  6);
    round2!(12, 13,  9, 11, 15, 10, 14,  8,  7,  2,  5,  3,  0,  1,  6,  4);
    round2!( 9, 14, 11,  5,  8, 12, 15,  1, 13,  3,  0, 10,  2,  6,  4,  7);
    round2!(11, 15,  5,  0,  1,  9,  8,  6, 14, 10,  2, 12,  3,  4,  7, 13);

    (
        [a0 ^ a8, a1 ^ a9, a2 ^ a10, a3 ^ a11, a4 ^ a12, a5 ^ a13, a6 ^ a14, a7 ^ a15],
        [b0 ^ b8, b1 ^ b9, b2 ^ b10, b3 ^ b11, b4 ^ b12, b5 ^ b13, b6 ^ b14, b7 ^ b15],
    )
}

#[inline(always)]
fn compress1(m: &[u32; 16], flags: u32) -> [u32; 8] {
    let (mut a0, mut a1, mut a2, mut a3) = (IV[0], IV[1], IV[2], IV[3]);
    let (mut a4, mut a5, mut a6, mut a7) = (IV[4], IV[5], IV[6], IV[7]);
    let (mut a8, mut a9, mut a10, mut a11) = (IV[0], IV[1], IV[2], IV[3]);
    let (mut a12, mut a13, mut a14, mut a15) = (0u32, 0u32, BLOCK_LEN as u32, flags);

    macro_rules! round1 {
        ($i0:expr,$i1:expr,$i2:expr,$i3:expr,$i4:expr,$i5:expr,$i6:expr,$i7:expr,
         $i8:expr,$i9:expr,$i10:expr,$i11:expr,$i12:expr,$i13:expr,$i14:expr,$i15:expr) => {
            half_col!(a0,a1,a2,a3,a4,a5,a6,a7,a8,a9,a10,a11,a12,a13,a14,a15, m, $i0,$i1,$i2,$i3,$i4,$i5,$i6,$i7);
            half_diag!(a0,a1,a2,a3,a4,a5,a6,a7,a8,a9,a10,a11,a12,a13,a14,a15, m, $i8,$i9,$i10,$i11,$i12,$i13,$i14,$i15);
        };
    }

    round1!( 0,  1,  2,  3,  4,  5,  6,  7,  8,  9, 10, 11, 12, 13, 14, 15);
    round1!( 2,  6,  3, 10,  7,  0,  4, 13,  1, 11, 12,  5,  9, 14, 15,  8);
    round1!( 3,  4, 10, 12, 13,  2,  7, 14,  6,  5,  9,  0, 11, 15,  8,  1);
    round1!(10,  7, 12,  9, 14,  3, 13, 15,  4,  0, 11,  2,  5,  8,  1,  6);
    round1!(12, 13,  9, 11, 15, 10, 14,  8,  7,  2,  5,  3,  0,  1,  6,  4);
    round1!( 9, 14, 11,  5,  8, 12, 15,  1, 13,  3,  0, 10,  2,  6,  4,  7);
    round1!(11, 15,  5,  0,  1,  9,  8,  6, 14, 10,  2, 12,  3,  4,  7, 13);

    [a0 ^ a8, a1 ^ a9, a2 ^ a10, a3 ^ a11, a4 ^ a12, a5 ^ a13, a6 ^ a14, a7 ^ a15]
}

#[inline(always)]
fn join_cv(left: [u32; 8], right: [u32; 8]) -> [u32; 16] {
    [
        left[0], left[1], left[2], left[3], left[4], left[5], left[6], left[7],
        right[0], right[1], right[2], right[3], right[4], right[5], right[6], right[7],
    ]
}

#[inline(never)]
fn hash2_chunks(chunk0: &[u8; CHUNK_LEN], chunk1: &[u8; CHUNK_LEN], idx0: u64) -> ([u32; 8], [u32; 8]) {
    let mut cv0 = IV;
    let mut cv1 = IV;
    for b in 0..16 {
        let flags = if b == 0 { CHUNK_START } else if b == 15 { CHUNK_END } else { 0 };
        let b0: &[u8; 64] = chunk0[b * BLOCK_LEN..(b + 1) * BLOCK_LEN].try_into().unwrap();
        let b1: &[u8; 64] = chunk1[b * BLOCK_LEN..(b + 1) * BLOCK_LEN].try_into().unwrap();
        let ma = load_words16(b0);
        let mb = load_words16(b1);
        (cv0, cv1) = compress2(cv0, cv1, &ma, &mb, idx0, idx0 + 1, flags);
    }
    (cv0, cv1)
}

#[inline(never)]
fn compress2_parents(ma: &[u32; 16], mb: &[u32; 16]) -> ([u32; 8], [u32; 8]) {
    compress2(IV, IV, ma, mb, 0, 0, PARENT)
}

fn blake3_hash_buf(buf: &[u8], _cvs: &mut [[u32; 8]]) -> [u8; 32] {
    let mut stack = [[0u32; 8]; 17];
    let mut sp = 0usize;
    let mut c = 0usize;
    while c < NUM_CHUNKS {
        let mut lv = [[0u32; 8]; 32];
        let mut i = 0usize;
        while i < 32 {
            let ch0: &[u8; CHUNK_LEN] = buf[(c + i) * CHUNK_LEN..(c + i + 1) * CHUNK_LEN].try_into().unwrap();
            let ch1: &[u8; CHUNK_LEN] = buf[(c + i + 1) * CHUNK_LEN..(c + i + 2) * CHUNK_LEN].try_into().unwrap();
            let (cv0, cv1) = hash2_chunks(ch0, ch1, (c + i) as u64);
            lv[i] = cv0;
            lv[i + 1] = cv1;
            i += 2;
        }

        let mut nxt = [[0u32; 8]; 16];
        let mut i = 0usize;
        while i < 32 {
            let pa = join_cv(lv[i], lv[i + 1]);
            let pb = join_cv(lv[i + 2], lv[i + 3]);
            let (p0, p1) = compress2_parents(&pa, &pb);
            nxt[i >> 1] = p0;
            nxt[(i >> 1) + 1] = p1;
            i += 4;
        }
        let mut i = 0usize;
        while i < 16 {
            let pa = join_cv(nxt[i], nxt[i + 1]);
            let pb = join_cv(nxt[i + 2], nxt[i + 3]);
            let (p0, p1) = compress2_parents(&pa, &pb);
            lv[i >> 1] = p0;
            lv[(i >> 1) + 1] = p1;
            i += 4;
        }
        let mut i = 0usize;
        while i < 8 {
            let pa = join_cv(lv[i], lv[i + 1]);
            let pb = join_cv(lv[i + 2], lv[i + 3]);
            let (p0, p1) = compress2_parents(&pa, &pb);
            nxt[i >> 1] = p0;
            nxt[(i >> 1) + 1] = p1;
            i += 4;
        }
        let pa = join_cv(nxt[0], nxt[1]);
        let pb = join_cv(nxt[2], nxt[3]);
        let (p0, p1) = compress2_parents(&pa, &pb);

        let flags = if c + 32 == NUM_CHUNKS && sp == 0 { PARENT | ROOT } else { PARENT };
        let mut cv = compress1(&join_cv(p0, p1), flags);

        let mut total = (c + 32) >> 5;
        while (total & 1) == 0 {
            sp -= 1;
            let flags = if c + 32 == NUM_CHUNKS && sp == 0 { PARENT | ROOT } else { PARENT };
            cv = compress1(&join_cv(stack[sp], cv), flags);
            total >>= 1;
        }
        stack[sp] = cv;
        sp += 1;
        c += 32;
    }
    let mut out = [0u8; 32];
    for i in 0..8 {
        out[i * 4..(i + 1) * 4].copy_from_slice(&stack[0][i].to_le_bytes());
    }
    out
}

fn main() {
    let mut buf = vec![0u8; BUF_SIZE];
    for (i, b) in buf.iter_mut().enumerate() {
        *b = (i % 251) as u8;
    }
    let mut cvs = vec![[0u32; 8]; NUM_CHUNKS];

    let mut out = blake3_hash_buf(&buf, &mut cvs); // warmup

    let mut times = [0.0f64; 7];
    for t in &mut times {
        let t0 = Instant::now();
        out = blake3_hash_buf(&buf, &mut cvs);
        *t = t0.elapsed().as_secs_f64() * 1000.0;
    }
    times.sort_by(|a, b| a.partial_cmp(b).unwrap());

    print!("HASH: ");
    for b in out {
        print!("{:02x}", b);
    }
    println!("\nTIME_MS: {:.4}", times[3]);
}
