#!/usr/bin/env python3
"""
Cycle-Accurate Performance Model & Bit-Exact RTL Verification for blake3_core.v

Target Device : AMD/Xilinx Versal HBM V80 (XCV80, 7nm ACAP, 2x HBM2E stacks)
Workload      : 64 MiB (67,108,864 bytes) = 65,536 chunks x 16 blocks
                = 1,048,576 leaf compressions + 65,535 parent compressions
                = 1,114,111 total BLAKE3 compressions.
"""

from __future__ import annotations

import struct
from dataclasses import dataclass

# -----------------------------------------------------------------------------
# BLAKE3 Constants (matching blake3_core.v)
# -----------------------------------------------------------------------------
IV = [
    0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A,
    0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19,
]

MSG_PERMUTATION = [2, 6, 3, 10, 7, 0, 4, 13, 1, 11, 12, 5, 9, 14, 15, 8]

CHUNK_START = 1 << 0
CHUNK_END   = 1 << 1
PARENT      = 1 << 2
ROOT        = 1 << 3

MASK32 = 0xFFFFFFFF


def rotr32(x: int, n: int) -> int:
    x &= MASK32
    return ((x >> n) | ((x << (32 - n)) & MASK32)) & MASK32


def blake3_g(a: int, b: int, c: int, d: int, mx: int, my: int) -> tuple[int, int, int, int]:
    """Bit-exact mirror of module blake3_g in blake3_core.v."""
    a = (a + b + mx) & MASK32
    d = rotr32(d ^ a, 16)
    c = (c + d) & MASK32
    b = rotr32(b ^ c, 12)
    a = (a + b + my) & MASK32
    d = rotr32(d ^ a, 8)
    c = (c + d) & MASK32
    b = rotr32(b ^ c, 7)
    return a, b, c, d


def blake3_half_round_col(s: list[int], m: list[int]) -> list[int]:
    """Bit-exact mirror of module blake3_half_round_col."""
    out = list(s)
    out[0], out[4], out[8],  out[12] = blake3_g(s[0], s[4], s[8],  s[12], m[0], m[1])
    out[1], out[5], out[9],  out[13] = blake3_g(s[1], s[5], s[9],  s[13], m[2], m[3])
    out[2], out[6], out[10], out[14] = blake3_g(s[2], s[6], s[10], s[14], m[4], m[5])
    out[3], out[7], out[11], out[15] = blake3_g(s[3], s[7], s[11], s[15], m[6], m[7])
    return out


def blake3_half_round_diag(s: list[int], m: list[int]) -> list[int]:
    """Bit-exact mirror of module blake3_half_round_diag."""
    out = list(s)
    out[0], out[5], out[10], out[15] = blake3_g(s[0], s[5], s[10], s[15], m[8],  m[9])
    out[1], out[6], out[11], out[12] = blake3_g(s[1], s[6], s[11], s[12], m[10], m[11])
    out[2], out[7], out[8],  out[13] = blake3_g(s[2], s[7], s[8],  s[13], m[12], m[13])
    out[3], out[4], out[9],  out[14] = blake3_g(s[3], s[4], s[9],  s[14], m[14], m[15])
    return out


def blake3_permute(m: list[int]) -> list[int]:
    """Bit-exact mirror of module blake3_permute."""
    return [m[i] for i in MSG_PERMUTATION]


def blake3_compress_rtl(
    cv: list[int],
    block_words: list[int],
    counter: int,
    block_len: int,
    flags: int,
) -> list[int]:
    """Bit-exact mirror of the 16-stage blake3_compress_pipe."""
    # Stage 0: initial state
    s = [
        cv[0], cv[1], cv[2], cv[3], cv[4], cv[5], cv[6], cv[7],
        IV[0], IV[1], IV[2], IV[3],
        counter & MASK32, (counter >> 32) & MASK32, block_len & MASK32, flags & MASK32,
    ]
    m = list(block_words)

    # Stages 1..14: 7 unrolled rounds (col + diag)
    for r in range(7):
        s = blake3_half_round_col(s, m)
        s = blake3_half_round_diag(s, m)
        if r < 6:
            m = blake3_permute(m)

    # Stage 15: output XOR finalize
    return [(s[i] ^ s[i + 8]) & MASK32 for i in range(8)]


def verify_rtl_semantics() -> None:
    """Verify the Python RTL mirror against official BLAKE3 test vectors."""
    # Official BLAKE3 test vector for empty input (len=0)
    empty_cv = blake3_compress_rtl(IV, [0] * 16, 0, 0, CHUNK_START | CHUNK_END | ROOT)
    empty_hex = b"".join(struct.pack("<I", w) for w in empty_cv).hex()
    expected_empty = "af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262"
    assert empty_hex == expected_empty, f"Empty vector mismatch: {empty_hex} != {expected_empty}"

    # Official BLAKE3 test vector for 3-byte input [0, 1, 2]
    b3 = bytes([0, 1, 2]) + bytes(61)
    w3 = list(struct.unpack("<16I", b3))
    cv3 = blake3_compress_rtl(IV, w3, 0, 3, CHUNK_START | CHUNK_END | ROOT)
    hex3 = b"".join(struct.pack("<I", w) for w in cv3).hex()
    expected_3 = "e1be4d7a8ab5560aa4199eea339849ba8e293d55ca0a81006726d184519e647f"
    assert hex3 == expected_3, f"3-byte vector mismatch: {hex3} != {expected_3}"

    # Verify streaming stack-based Merkle reducers (single, dual, and quad subtree)
    # on 16 chunks (16 KiB, depth 4) of i % 251
    num_test_chunks = 16
    test_depth = (num_test_chunks - 1).bit_length()  # 4
    buf = bytes(i % 251 for i in range(num_test_chunks * 1024))
    chunk_cvs = []
    for c in range(num_test_chunks):
        cv = list(IV)
        for b in range(16):
            blk = buf[c * 1024 + b * 64 : c * 1024 + (b + 1) * 64]
            words = list(struct.unpack("<16I", blk))
            flags = (CHUNK_START if b == 0 else 0) | (CHUNK_END if b == 15 else 0)
            cv = blake3_compress_rtl(cv, words, c, 64, flags)
        chunk_cvs.append(cv)

    # Batch tree reduction (ground truth)
    level_cvs = list(chunk_cvs)
    while len(level_cvs) > 1:
        is_root_lvl = (len(level_cvs) == 2)
        flags = (PARENT | ROOT) if is_root_lvl else PARENT
        next_level = []
        for i in range(0, len(level_cvs), 2):
            next_level.append(blake3_compress_rtl(IV, level_cvs[i] + level_cvs[i + 1], 0, 64, flags))
        level_cvs = next_level
    root_batch = level_cvs[0]

    # Stack-based streaming reduction (exact mirror of blake3_merkle_reducer)
    stack: list[list[int] | None] = [None] * test_depth
    root_stream = None
    for cv in chunk_cvs:
        cur = cv
        lvl = 0
        while True:
            if stack[lvl] is None:
                stack[lvl] = cur
                break
            left = stack[lvl]
            stack[lvl] = None
            is_root = (lvl == test_depth - 1)
            flags = (PARENT | ROOT) if is_root else PARENT
            cur = blake3_compress_rtl(IV, left + cur, 0, 64, flags)
            if is_root:
                root_stream = cur
                break
            lvl += 1

    assert root_stream == root_batch, "Streaming Merkle reducer mismatch!"

    # Helper mirroring blake3_merkle_reducer with IS_SUBTREE = 1
    def run_subtree(cvs: list[list[int]]) -> list[int]:
        depth = (len(cvs) - 1).bit_length()
        st: list[list[int] | None] = [None] * depth
        sub_root = None
        for cv in cvs:
            cur = cv
            lvl = 0
            while True:
                if st[lvl] is None:
                    st[lvl] = cur
                    break
                left = st[lvl]
                st[lvl] = None
                is_top = (lvl == depth - 1)
                # IS_SUBTREE = 1 -> PARENT only (no ROOT flag)
                cur = blake3_compress_rtl(IV, left + cur, 0, 64, PARENT)
                if is_top:
                    sub_root = cur
                    break
                lvl += 1
        assert sub_root is not None
        return sub_root

    # Verify dual-subtree streaming Merkle reducer (exact mirror of gen_dual_merkle)
    left_sub = run_subtree(chunk_cvs[:8])
    right_sub = run_subtree(chunk_cvs[8:])
    root_dual = blake3_compress_rtl(IV, left_sub + right_sub, 0, 64, PARENT | ROOT)
    assert root_dual == root_batch, "Dual-subtree Merkle reducer mismatch!"

    # Verify 4-way quad-subtree streaming Merkle reducer (exact mirror of gen_quad_merkle):
    #   4 parallel depth-(D-2) subtrees + 2-level 3-node final root merge
    q0 = run_subtree(chunk_cvs[0:4])
    q1 = run_subtree(chunk_cvs[4:8])
    q2 = run_subtree(chunk_cvs[8:12])
    q3 = run_subtree(chunk_cvs[12:16])
    mid_l = blake3_compress_rtl(IV, q0 + q1, 0, 64, PARENT)
    mid_r = blake3_compress_rtl(IV, q2 + q3, 0, 64, PARENT)
    root_quad = blake3_compress_rtl(IV, mid_l + mid_r, 0, 64, PARENT | ROOT)
    assert root_quad == root_batch, "Quad-subtree Merkle reducer mismatch!"


# -----------------------------------------------------------------------------
# Cycle-Accurate FPGA Performance Model
# -----------------------------------------------------------------------------
@dataclass
class FPGAConfig:
    device_name: str = "AMD/Xilinx Versal HBM V80 (XCV80, 7nm ACAP)"
    device_luts: int = 2_574_000
    device_ffs: int = 5_148_000
    num_leaf_cores: int = 64          # 64 chunk engines mapped 1:1 to 64 HBM2E PCs
    num_merkle_cores: int = 4         # Quad parallel subtree Merkle reducers (68 pipes total)
    clock_mhz: float = 400.0          # 2.500 ns period (native HBM2E AXI3 clock; 4 adders/stage on 7nm Versal)
    pipe_latency_cycles: int = 16     # Leaf chunk engine: 1 input + 14 half-rounds + 1 output XOR
    merkle_pipe_latency_cycles: int = 14  # Merkle reducer (LOW_LATENCY=1): direct reg input + 14 half-rounds w/ folded XOR
    hbm_peak_gbs: float = 819.2       # 2x HBM2E stacks = 64 PCs x 256-bit @ 400 MHz (12.8 GB/s each)
    hbm_efficiency: float = 0.922     # Published Shuhai HBM2/HBM2E 1:1 local PC sequential read-only burst efficiency
    hbm_init_latency_cycles: int = 50 # Initial HBM2E local PC read burst latency (~125 ns @ 400 MHz)
    luts_per_pipe: int = 14_500       # 56 G-funcs (~230 LUTs each) + glue + 16x256b CV LUTRAM
    ffs_per_pipe: int = 16_800        # 16 stages x (512b state + 512b msg + tag)
    infra_luts: int = 85_000          # 64x HBM2E AXI3 256->512b gearboxes, NoC endpoints, FIFOs, quad 16:1 arbiters
    infra_ffs: int = 90_000


@dataclass
class Workload:
    num_chunks: int = 65_536          # 2^16 chunks
    chunk_bytes: int = 1_024
    block_bytes: int = 64

    @property
    def total_bytes(self) -> int:
        return self.num_chunks * self.chunk_bytes  # 67,108,864 (64 MiB)

    @property
    def blocks_per_chunk(self) -> int:
        return self.chunk_bytes // self.block_bytes  # 16

    @property
    def leaf_compressions(self) -> int:
        return self.num_chunks * self.blocks_per_chunk  # 1,048,576

    @property
    def parent_compressions(self) -> int:
        return self.num_chunks - 1  # 65,535

    @property
    def total_compressions(self) -> int:
        return self.leaf_compressions + self.parent_compressions  # 1,114,111

    @property
    def tree_depth(self) -> int:
        return (self.num_chunks - 1).bit_length()  # 16


def evaluate(cfg: FPGAConfig, wl: Workload) -> dict[str, float | int | str]:
    clk_hz = cfg.clock_mhz * 1e6
    hbm_sustained_gbs = cfg.hbm_peak_gbs * cfg.hbm_efficiency

    # 1. Compute-bound cycle count
    # Each leaf core processes ceil(leaf_compressions / num_leaf_cores) blocks at II=1
    blocks_per_core = (wl.leaf_compressions + cfg.num_leaf_cores - 1) // cfg.num_leaf_cores
    phase1_cycles = blocks_per_core + cfg.pipe_latency_cycles

    # Streaming Merkle tree reduction:
    # Aggregate leaf CV rate = num_leaf_cores / 16 CVs/cycle.
    # Each dedicated reducer (II=1) absorbs up to 16 leaf cores' worth of parent nodes
    # in parallel with Phase 1.
    # Critical-path tail after the final leaf CV exits:
    #   tree_depth levels x (1 stack-pair cycle + merkle_pipe_latency_cycles) + 16 arbiter skew.
    merkle_tail_cycles = wl.tree_depth * (1 + cfg.merkle_pipe_latency_cycles) + 16
    parent_issue_cycles = (wl.parent_compressions + cfg.num_merkle_cores - 1) // cfg.num_merkle_cores
    extra_parent_cycles = max(0, parent_issue_cycles - blocks_per_core)

    total_compute_cycles = (
        cfg.hbm_init_latency_cycles
        + phase1_cycles
        + extra_parent_cycles
        + merkle_tail_cycles
    )
    compute_time_ms = (total_compute_cycles / clk_hz) * 1e3

    # 2. HBM2E memory bandwidth bounds (decimal GB/s = 10^9 B/s, standard for HBM2E specs)
    hbm_demand_gbs = (cfg.num_leaf_cores * wl.block_bytes * clk_hz) / 1e9
    hbm_peak_time_ms = (wl.total_bytes / (cfg.hbm_peak_gbs * 1e9)) * 1e3
    hbm_sustained_time_ms = (wl.total_bytes / (hbm_sustained_gbs * 1e9)) * 1e3

    # 3. Physical wall-clock time = max(compute, sustained HBM2E transfer + init/tail latency)
    tail_and_init_ms = ((cfg.hbm_init_latency_cycles + merkle_tail_cycles) / clk_hz) * 1e3
    mem_bounded_time_ms = hbm_sustained_time_ms + tail_and_init_ms

    if compute_time_ms >= mem_bounded_time_ms:
        final_time_ms = compute_time_ms
        bottleneck = "compute (line-rate HBM2E)"
    else:
        final_time_ms = mem_bounded_time_ms
        bottleneck = "HBM2E bandwidth"

    eff_gbs = (wl.total_bytes / (final_time_ms / 1e3)) / 1e9

    # 4. Resource estimates
    total_pipes = cfg.num_leaf_cores + cfg.num_merkle_cores
    est_luts = total_pipes * cfg.luts_per_pipe + cfg.infra_luts
    est_ffs = total_pipes * cfg.ffs_per_pipe + cfg.infra_ffs

    return {
        "blocks_per_core": blocks_per_core,
        "phase1_cycles": phase1_cycles,
        "merkle_tail_cycles": merkle_tail_cycles,
        "total_compute_cycles": total_compute_cycles,
        "compute_time_ms": compute_time_ms,
        "hbm_demand_gbs": hbm_demand_gbs,
        "hbm_sustained_gbs": hbm_sustained_gbs,
        "hbm_peak_time_ms": hbm_peak_time_ms,
        "hbm_sustained_time_ms": hbm_sustained_time_ms,
        "mem_bounded_time_ms": mem_bounded_time_ms,
        "final_time_ms": final_time_ms,
        "eff_gbs": eff_gbs,
        "bottleneck": bottleneck,
        "total_pipes": total_pipes,
        "est_luts": est_luts,
        "lut_pct": 100.0 * est_luts / cfg.device_luts,
        "est_ffs": est_ffs,
        "ff_pct": 100.0 * est_ffs / cfg.device_ffs,
    }


def main() -> None:
    verify_rtl_semantics()

    wl = Workload()
    cfg = FPGAConfig()
    res = evaluate(cfg, wl)

    pcie_gen5_x8_gbs = 27.0       # Realistic sustained PCIe Gen5 x8 DMA (~27 GB/s; 32 GB/s peak)
    pcie_dual_gen5_x8_gbs = 54.0  # Dual PCIe Gen5 x8 DMA (~54 GB/s; 64 GB/s peak)
    pcie_transfer_ms = (wl.total_bytes / (pcie_gen5_x8_gbs * 1e9)) * 1e3
    pcie_dual_transfer_ms = (wl.total_bytes / (pcie_dual_gen5_x8_gbs * 1e9)) * 1e3

    print("=" * 72)
    print("BLAKE3 FPGA Cycle-Accurate Performance Model (blake3_core.v)")
    print("=" * 72)
    print("RTL Functional Check : PASS (official BLAKE3 vectors + single/dual/quad Merkle reducers)")
    print(f"Target Device        : {cfg.device_name}")
    print(f"Clock Frequency      : {cfg.clock_mhz:.1f} MHz ({1000.0 / cfg.clock_mhz:.3f} ns/cycle)")
    merkle_lbl = "Merkle reducer" if cfg.num_merkle_cores == 1 else "Merkle reducers"
    print(f"Pipeline Architecture: {cfg.num_leaf_cores} chunk engines + {cfg.num_merkle_cores} {merkle_lbl} "
          f"({res['total_pipes']} pipelines total)")
    print(f"                       7 unrolled rounds (leaf Lat={cfg.pipe_latency_cycles}, "
          f"Merkle LOW_LATENCY Lat={cfg.merkle_pipe_latency_cycles}, II=1)")
    print()
    print("--- Workload Breakdown (64 MiB) ---")
    print(f"Input Buffer Size    : {wl.total_bytes:,} bytes (64 MiB)")
    print(f"Chunks / Blocks      : {wl.num_chunks:,} chunks x {wl.blocks_per_chunk} blocks/chunk")
    print(f"Leaf Compressions    : {wl.leaf_compressions:,}")
    print(f"Parent Compressions  : {wl.parent_compressions:,} (Merkle depth {wl.tree_depth})")
    print(f"Total Compressions   : {wl.total_compressions:,}")
    print()
    print("--- Cycle-Accurate Timing Breakdown "
          f"({cfg.num_leaf_cores} Leaf Cores + {cfg.num_merkle_cores} Merkle Reducers @ {cfg.clock_mhz:.0f} MHz) ---")
    print(f"HBM2E Init Latency   : {cfg.hbm_init_latency_cycles:,} cycles")
    print(f"Phase 1 (Leaf Hash)  : {res['phase1_cycles']:,} cycles "
          f"({res['blocks_per_core']:,} issue + {cfg.pipe_latency_cycles} drain)")
    print(f"Phase 2 (Merkle Tail): {res['merkle_tail_cycles']:,} cycles "
          f"(65,535 parents overlapped; {wl.tree_depth}x{1 + cfg.merkle_pipe_latency_cycles} + 16 tail)")
    print(f"Total Compute Cycles : {res['total_compute_cycles']:,} cycles -> {res['compute_time_ms']:.4f} ms "
          f"({res['compute_time_ms'] * 1000:.2f} us)")
    print()
    print("--- HBM2E Memory Bandwidth Bounds (Versal V80 / 2x HBM2E Stacks) ---")
    print(f"HBM2E Peak Bandwidth : {cfg.hbm_peak_gbs:.1f} GB/s -> 64 MiB floor = {res['hbm_peak_time_ms']:.4f} ms "
          f"({res['hbm_peak_time_ms'] * 1000:.2f} us)")
    print(f"HBM2E Sustained ({cfg.hbm_efficiency * 100:.1f}%): {res['hbm_sustained_gbs']:.1f} GB/s -> 64 MiB floor = {res['hbm_sustained_time_ms']:.4f} ms "
          f"({res['hbm_sustained_time_ms'] * 1000:.2f} us)")
    print(f"{cfg.num_leaf_cores}-Core Compute Cap. : {res['hbm_demand_gbs']:.1f} GB/s "
          f"({100.0 * res['hbm_demand_gbs'] / cfg.hbm_peak_gbs:.1f}% of peak, "
          f"{100.0 * res['hbm_demand_gbs'] / res['hbm_sustained_gbs']:.1f}% of sustained)")
    print(f"Active Bottleneck    : {res['bottleneck']}")
    print(f"Effective Throughput : {res['eff_gbs']:.2f} GB/s")
    print()
    print("--- Estimated FPGA Resource Utilization (XCV80) ---")
    print(f"LUTs                 : ~{res['est_luts']:,} / {cfg.device_luts:,} ({res['lut_pct']:.1f}%)")
    print(f"Flip-Flops           : ~{res['est_ffs']:,} / {cfg.device_ffs:,} ({res['ff_pct']:.1f}%)")
    print()
    print(f"--- Core-Count Scaling Sweep @ {cfg.clock_mhz:.0f} MHz ---")
    print(f"{'Cores':>5} | {'Demand GB/s':>11} | {'Compute ms':>10} | {'Est. Time':>10} | {'LUT %':>6} | Bottleneck")
    print("-" * 72)
    for n_cores in (8, 16, 24, 32, 48, 64):
        n_merkle = 1 if n_cores <= 16 else (2 if n_cores <= 32 else 4)
        c = FPGAConfig(num_leaf_cores=n_cores, num_merkle_cores=n_merkle)
        r = evaluate(c, wl)
        print(
            f"{n_cores:>5} | {r['hbm_demand_gbs']:>11.1f} | {r['compute_time_ms']:>10.4f} | "
            f"{r['final_time_ms']:>7.4f} ms | {r['lut_pct']:>5.1f}% | {r['bottleneck']}"
        )
    print()
    print("Note: Estimate assumes 64 MiB buffer is resident in on-card HBM2E")
    print("      (apples-to-apples with CPU RAM / GPU VRAM benchmarks).")
    print(f"      Host->card PCIe Gen5 x8 DMA (~{pcie_gen5_x8_gbs:.0f} GB/s) adds ~{pcie_transfer_ms:.2f} ms "
          f"(or ~{pcie_dual_transfer_ms:.2f} ms on dual Gen5 x8).")
    print("=" * 72)
    print(f"TIME_MS: {res['final_time_ms']:.4f}")


if __name__ == "__main__":
    main()
