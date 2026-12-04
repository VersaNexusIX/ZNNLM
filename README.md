<p align="center">
  <img src="assets/znnlm-hero.jpg" alt="ZNNLM Hero Banner" width="100%">
</p>

<p align="center">
  <img src="assets/znnlm-logo.jpg" alt="ZNNLM Official Monogram Logo" width="128">
</p>

<h1 align="center">ZNNLM: Zig and Nim Language Merge</h1>

<p align="center">
  <a href="VERSION"><img src="https://img.shields.io/badge/version-1.1.0-111317?style=flat-square&labelColor=C6FF00&color=111317" alt="Version 1.1.0"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache%202.0-111317?style=flat-square" alt="Apache 2.0"></a>
  <a href="docs/ZNNLM-Architecture.md"><img src="https://img.shields.io/badge/core-Zig%200.16%20%2B%20Nim%202.x-111317?style=flat-square" alt="Core"></a>
  <a href="docs/COMPARISON.md"><img src="https://img.shields.io/badge/enterprise-304.98ms%20vs%20C11%20382.06ms-111317?style=flat-square&labelColor=C6FF00&color=111317" alt="Enterprise Speed"></a>
  <a href="docs/GETTING-STARTED.md"><img src="https://img.shields.io/badge/platforms-Linux%20%7C%20Android%20ARM64-111317?style=flat-square" alt="Platforms"></a>
</p>

<p align="center">
  <strong>Fast &amp; Safe Systems Language</strong><br>
  Deterministic Zig Core | Formal Nim Contracts | Native System Libraries | Vulkan GPU &amp; SIMD Compute | Hardened ELF Output
</p>

---

**ZNNLM** merges the deterministic low-level execution of **Zig** (`comptime`, explicit SIMD vectors, arbitrary bit-width integers, quad-precision `f128`) with the contract discipline (`requires`, `ensures`) and deterministic ORC memory safety of **Nim** inside one hardened native toolchain.

With `make install`, ZNNLM deploys its native system libraries (`use sys`, `use gpu`, `use math`) directly into `$(PREFIX)/lib/znnlm/`, allowing any `.zn` program anywhere on the system to harness 8-core Futex thread pooling, 4-wide NEON/AVX SIMD, cached Vulkan SPIR-V GPU compute, hardware ARM64 CRC32C, and scientific quad-precision math without external packages or internet access.

---

## Core Capabilities

- **Installed Native System Libraries (`use sys`, `use gpu`, `use math`)**: Zero-boilerplate system imports resolved via strict fail-closed allowlist and `O_NOFOLLOW` staging, modeled after `libc` and `libm`.
- **C11-Exceeding Enterprise Performance in `ReleaseSafe`**: Outperforms both **C11 `-O3`** (`304.98 ms` vs `382.06 ms`, **+25.3% faster**) and **Rust Edition 2024** (`520.60 ms`, **+70.7% faster**) across a 6-workload enterprise data center suite while keeping bounds checks, overflow checks, and contracts active.
- **Heterogeneous CPU + GPU Compute Engine**: Hybrid Spin-Then-Futex `ThreadPool` (0% idle CPU, all online cores active), 4-wide NEON/AVX SIMD, persistent cached `VulkanSession` (SPIR-V 1.0 + 48-bit GPU hardware timestamps via `dlopen` without SDK headers), multi-GPU driver probing (Vulkan, OpenCL, CUDA, ROCm HIP), and self-calibrating `ExecutionPlanner`.
- **Scientific & Exact Mathematics**: Built-in `Rational` (`i128/i128`), `Dual128` forward-mode automatic differentiation, quad-precision `f128` linear solvers and Simpson integration, `Complex64` Radix-2 FFT/IFFT, hardware ARM64 `crc32cx` / Slicing-by-8 CRC32C, and register-unrolled 4-limb Curve25519.
- **Defense-in-Depth Compiler & Binary Security**: Zero `system()` calls (`fork`/`execvp`/`waitpid` only), fail-closed blocking of command injection, path traversal, `staticExec`, argument injection, malformed SPIR-V, and >256 MB OOM GPU allocations. All binaries ship with `PIE`, `NX`, `Full RELRO`, and 64-byte `PT_TLS` alignment.

---

## 7-Layer System Architecture

<p align="center">
  <img src="assets/znnlm-pipeline.jpg" alt="ZNNLM Compilation Pipeline" width="100%">
</p>

```text
+-----------------------------------------------------------------------------+
| LAYER 1: CLI & INPUT SECURITY GATE (src/znnlm_driver.c)                     |
| Zero system() | fork/execvp/waitpid | Anti-Injection/Traversal | O_NOFOLLOW |
+-----------------------------------------------------------------------------+
                                      |
                                      v
+-----------------------------------------------------------------------------+
| LAYER 2: PARSER & DESIGN-BY-CONTRACT GATE (.zn -> main.zig)                 |
| System Lib Allowlist (use sys/gpu/math) | Block staticExec | requires/ensures|
+-----------------------------------------------------------------------------+
                                      |
                                      v
+-----------------------------------------------------------------------------+
| LAYER 3: PARALLEL COMPILER CORE (Zig 0.16 Core + Nim Safe Auto-Bridge)      |
| Concurrent Nim (--mm:orc, checks:on) + Zig (-OReleaseSafe -fPIC -mcpu=native)|
+-----------------------------------------------------------------------------+
                                      |
                                      v
+-----------------------------------------------------------------------------+
| LAYER 4: HETEROGENEOUS COMPUTE & ADAPTIVE PLANNER (lib/std/znnlm_gpu.zig)   |
| Futex 8-Core Pool | 4-Wide SIMD | Cached VulkanSession | ExecutionPlanner   |
+-----------------------------------------------------------------------------+
                                      |
                                      v
+-----------------------------------------------------------------------------+
| LAYER 5: RUNTIME GPU & MEMORY GUARDRAILS                                    |
| SPIR-V Magic/Size Gate | <=256 MB Buffer Cap | 10s Fence Timeout | DiffCheck|
+-----------------------------------------------------------------------------+
                                      |
                                      v
+-----------------------------------------------------------------------------+
| LAYER 6: SCIENTIFIC MATH & FAST PRIMITIVES (znnlm_math.zig, znnlm_sys.zig)  |
| Rational | Dual128 | f128 Solver | FFT 64K | ARM64 crc32cx | Curve25519     |
+-----------------------------------------------------------------------------+
                                      |
                                      v
+-----------------------------------------------------------------------------+
| LAYER 7: HARDENED NATIVE LINKER & ELF OUTPUT (gcc + PT_TLS 64B)             |
| Standalone ~266 KB Binary | PIE=YES | NX=YES | FULL_RELRO=YES | ARM64/Linux |
+-----------------------------------------------------------------------------+
```

---

## Quick Start

```bash
git clone https://github.com/VersaNexusIX/ZNNLM.git
cd ZNNLM
make install
znnlm
```

Run the bundled hardware probe and verification suites:

```bash
znnlm gpu
znnlm run examples/math_scientific_suite.zn
znnlm run examples/gpu_parallel_compute.zn
```

### Zero-Boilerplate System Library Example

After `make install`, any `.zn` file in any directory can import `sys`, `gpu`, and `math` directly:

```zig
use sys
use gpu
use math

pub fn main() void {
    const t0 = sys.nowMs();
    const exact = math.Rational.init(1, 3).add(math.Rational.init(1, 6));
    ensures(exact.eql(math.Rational.init(1, 2)));
    std.debug.print("Exact: {d}/{d} | Cores: {d} | Elapsed: {d:.3} ms\n", .{
        exact.num, exact.den, gpu.cpuCount(), sys.nowMs() - t0,
    });
}
```

---

## Verified Benchmark Presentation

All benchmarks ran **100% offline** on **Android ARM64 (Termux, 8-core Snapdragon 665, Qualcomm Adreno 610 Vulkan 1.1.128)** with identical inputs, strict differential output verification, and zero external crates or packages.

### 1. Enterprise Data Center 3-Way Showdown (Lower is Better)

```text
ZNNLM 1.1.0 (ReleaseSafe)  [################--------------]  304.98 ms  (1.00x - FASTEST)
C11 -O3 (Unsafe Baseline)  [####################----------]  382.06 ms  (+25.3% slower)
Rust Ed. 2024 (ReleaseSafe)[###########################---]  520.60 ms  (+70.7% slower)
```

| Workload | ZNNLM 1.1.0 (`ReleaseSafe`, 8c) | C11 `-O3` (`Unsafe`, 8c) | Rust Edition 2024 (`ReleaseSafe`, 8c) | Differential Checksum |
| :--- | ---: | ---: | ---: | :--- |
| **Binary Size** | **266 KB** (273,080 B) | 18 KB (19,304 B) | 673 KB (689,280 B) | All `PIE/NX/FULL_RELRO` |
| **DC-01** KV OLTP (1M ops) | 62.74 ms (15.94 Mops/s) | 61.78 ms (16.19 Mops/s) | **58.93 ms** (16.97 Mops/s) | `xor=0xd0673bc63fd98885` |
| **DC-02** HTTP Parser (500K) | **43.55 ms** (522.4 MB/s) | 59.81 ms (380.4 MB/s) | 68.17 ms (333.7 MB/s) | `lat_sum=7924286340` |
| **DC-03** WAL 16 MB (CRC32C+RLE) | **88.72 ms** (189.1 MB/s) | 121.77 ms (137.8 MB/s) | 244.14 ms (68.7 MB/s) | `ratio=1.78x`, `crc=0x0` |
| **DC-04** OLAP Scan (4M rows) | 31.41 ms (127.3 Mrow/s) | 30.11 ms (132.8 Mrow/s) | **22.31 ms** (179.3 Mrow/s) | `rev=4915791173` |
| **DC-05** Order Book (400K) | 28.73 ms (`p99=1302 ns`) | 28.43 ms (`p99=1250 ns`) | **18.68 ms** (`p99=781 ns`) | `trades=282489` |
| **DC-06** Curve25519 + FFT 64K | **49.83 ms** (`2.12e-12`) | 80.16 ms (`2.14e-12`) | 108.37 ms (`2.12e-12`) | `2000/2000 PASS` |
| **TOTAL (6 Workloads)** | **304.98 ms** | **382.06 ms** | **520.60 ms** | **100% Identical** |

### 2. Heterogeneous GPU (Adreno 610 Vulkan) & 8-Core NEON SIMD

| Workload | CPU Scalar | ZNNLM 8-Core SIMD + Futex | ZNNLM Warm Vulkan Wall | Adreno 610 GPU Timestamp | Parity |
| :--- | ---: | ---: | ---: | ---: | :--- |
| **ARX-32 Medium** (64K x 16) | 3.80 ms | **0.80 ms** (82.08 MH/s, 4.76x) | 7.59 ms | 0.99 ms | `mismatches=0` |
| **ARX-32 Heavy** (1M x 64) | 294.85 ms | **23.28 ms** (45.05 MH/s, 12.67x) | 76.70 ms | 57.44 ms | `mismatches=0` |
| **FP32 Nonlinear** (512K x 64) | 677.78 ms | **22.97 ms** (11.68 GFLOP/s, 29.50x) | 27.93 ms (9.61 GFLOP/s) | **16.85 ms (15.93 GFLOP/s)** | `max_err=1.79e-7` |

### 3. Scientific Mathematics & Mass Infrastructure Defense

| Suite / Workload | ZNNLM 1.1.0 Result | Runtime | Reference / Comparison |
| :--- | :--- | ---: | :--- |
| **Exact `Rational` (`i128`)** | `1/3 + 1/6 = 1/2` (exact) | < 0.01 ms | Native zero-loss rational arithmetic |
| **`Dual128` AutoDiff Root** | `sqrt(2)` error `1.926e-34` | **0.014 ms** | 34-digit forward-mode autodiff |
| **Simpson `f128` Integral (Pi)** | error `6.200e-22` | **1.22 ms** | Exceeds IEEE-754 `f64` by 6 orders |
| **Hilbert H12 Linear System** | forward error **`2.665e-19`** | **0.19 ms** | Rust `f64` forward error `3.561e-1` |
| **Complex64 FFT + IFFT 64K** | roundtrip error `2.120e-12` | **15.00 ms** | Native Radix-2 spectral transform |
| **1M-Packet Defense (DDoS+WAF+SSRF)** | **4,399,526 pkt/s** | **227.30 ms** | Rust: 227.51 ms; DDoS 33.2% faster |
| **Compiler & Runtime Security Audit** | **5/5 PASS (Fail-Closed)** | 2 ms gate | Blocks injection, traversal, `staticExec`, SPIR-V/OOM |

---

## Documentation Index

| Document | Contents |
| :--- | :--- |
| [docs/GETTING-STARTED.md](docs/GETTING-STARTED.md) | Installation, Termux ARM64 & Linux setup, and verification commands |
| [docs/LANGUAGE-GUIDE.md](docs/LANGUAGE-GUIDE.md) | `use sys/gpu/math` API reference, contracts, and dual-ecosystem imports |
| [docs/CLI-REFERENCE.md](docs/CLI-REFERENCE.md) | Essential CLI commands, flags, and exit guarantees |
| [docs/ZNNLM-Architecture.md](docs/ZNNLM-Architecture.md) | Complete 7-layer architecture and fail-closed security boundaries |
| [docs/COMPARISON.md](docs/COMPARISON.md) | Full benchmark tables comparing ZNNLM 1.1.0 vs C11 and Rust Edition 2024 |
| [docs/ZNNLM-Benchmark-Presentation.md](docs/ZNNLM-Benchmark-Presentation.md) | Executive benchmark presentation with ASCII charts and methodology |
| [CHANGELOG.md](CHANGELOG.md) | Version history and release notes |

---

## License

Copyright 2026 VersaNexusIX. Licensed under the [Apache License 2.0](LICENSE). See [NOTICE](NOTICE) for upstream attributions.
