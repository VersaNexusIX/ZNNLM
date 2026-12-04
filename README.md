# ZNNLM 1.1.0

**ZNNLM (Zig and Nim Language Merge)** is a Fast & Safe systems programming language combining a deterministic Zig core, Nim contract safety, installed native system libraries (`use sys`, `use gpu`, `use math`), heterogeneous CPU SIMD + Vulkan GPU compute, and fail-closed compiler and binary hardening.

Licensed under the **Apache License 2.0**.

## Core Architecture (7 Layers)

| Layer | Component | Responsibility |
| :--- | :--- | :--- |
| **1. CLI & Input Security Gate** | `src/znnlm_driver.c` | Process execution via `fork`/`execvp`/`waitpid` (zero `system()`), fail-closed blocking of command injection, path traversal (`../`), argument injection (`-`), and symlink attacks (`O_NOFOLLOW`). Driver hardened with `PIE`, `NX`, `Full RELRO`, `-fstack-protector-strong`, and `-D_FORTIFY_SOURCE=2`. |
| **2. Parser & Contract Gate** | `.zn` Contract Engine | Validates imports, blocks compile-time arbitrary execution (`staticExec`), and enforces `requires(...)` / `ensures(...)` invariants fail-closed. |
| **3. Parallel Compiler Core** | Zig Core + Nim Auto-Bridge | Compiles Nim modules (`--mm:orc`, bounds/overflow/range checks) concurrently with Zig (`-OReleaseSafe -fPIC -fstrip -mcpu=native`). |
| **4. Heterogeneous Compute & Planner** | `lib/std/znnlm_gpu.zig` | Hybrid Spin-Then-Futex `ThreadPool` (0% idle CPU, all online cores active), 4-wide NEON/AVX SIMD, persistent cached `VulkanSession` (SPIR-V 1.0 + hardware timestamps via `dlopen`), OpenCL/CUDA/ROCm probe, and self-calibrating `ExecutionPlanner`. |
| **5. Runtime GPU & Memory Guardrails** | SPIR-V & Bounds Gate | Validates SPIR-V magic/size before driver submission, caps allocations (`<= 256 MB`), enforces a 10-second finite GPU fence timeout, and supports differential verification. |
| **6. Scientific Math & Fast Primitives** | `lib/std/znnlm_math.zig`, `znnlm_sys.zig` | Exact `Rational` (`i128`), `Dual128` autodiff, `f128` linear solver & Simpson integration, `Complex64` FFT/IFFT, ARM64 hardware `crc32cx` / Slicing-by-8 CRC32C, 4-limb Curve25519, overflow-bounded `parseU64Safe`, and fail-closed RLE. |
| **7. Hardened Native Linker** | ELF Output (`PT_TLS 64B`) | Produces compact standalone ELF binaries (~266 KB) with `PIE`, `NX`, `Full RELRO`, and 64-byte `PT_TLS` alignment for Linux and Android ARM64 (Termux). |

## Install & Quick Start

```bash
make install
znnlm gpu
znnlm run examples/math_scientific_suite.zn
znnlm run examples/gpu_parallel_compute.zn
```

`make install` installs the `znnlm` binary to `$(PREFIX)/bin` and the system libraries (`sys`, `gpu`, `math`) to `$(PREFIX)/lib/znnlm/`. Any `.zn` program in any directory can import them directly:

```zig
use sys
use gpu
use math

pub fn main() void {
    const r = math.Rational.init(1, 3).add(math.Rational.init(1, 6));
    ensures(r.eql(math.Rational.init(1, 2)));
    std.debug.print("1/3 + 1/6 = {d}/{d} ({d} cores)\n", .{ r.num, r.den, gpu.cpuCount() });
}
```

## Verified Hardware Benchmarks (Android ARM64 Termux + Adreno 610)

All benchmarks ran 100% offline with identical inputs, differential checksum parity, and strict `ReleaseSafe` flags (`ZNNLM -OReleaseSafe -mcpu=native` vs `Rust --edition=2024 -C opt-level=3 -C overflow-checks=on -C debug-assertions=on -C target-cpu=native` vs `C11 -O3 -march=native`).

### Enterprise Data Center 6-Workload Suite

| Workload | ZNNLM 1.1.0 (`ReleaseSafe`) | C11 `-O3` (`Unsafe`) | Rust Edition 2024 (`ReleaseSafe`) |
| :--- | ---: | ---: | ---: |
| **Binary Size & Hardening** | **266 KB** (`PIE/NX/RELRO`) | 18 KB (no safety checks) | 673 KB (`PIE/NX/RELRO`) |
| **DC-01** KV OLTP (1M ops) | 62.74 ms | 61.78 ms | **58.93 ms** |
| **DC-02** HTTP Parser (500K req) | **43.55 ms** (522.4 MB/s) | 59.81 ms (380.4 MB/s) | 68.17 ms (333.7 MB/s) |
| **DC-03** WAL 16 MB (CRC32C+RLE) | **88.72 ms** (189.1 MB/s) | 121.77 ms (137.8 MB/s) | 244.14 ms (68.7 MB/s) |
| **DC-04** OLAP Scan (4M rows) | 31.41 ms | 30.11 ms | **22.31 ms** |
| **DC-05** Order Book (400K) | 28.73 ms | 28.43 ms | **18.68 ms** |
| **DC-06** Curve25519 + FFT 64K | **49.83 ms** | 80.16 ms | 108.37 ms |
| **TOTAL (6 Workloads)** | **304.98 ms** | 382.06 ms (+25.3% slower) | 520.60 ms (+70.7% slower) |

### GPU, SIMD & Scientific Math Highlights

- **Adreno 610 Vulkan Compute (SPIR-V 1.0, 48-bit GPU timestamp):** `16.85 ms` (**15.93 GFLOP/s**, `max_err = 1.79e-7`) on 512K×64 nonlinear FP32; `0` mismatches across 1,048,576 ARX-32 hashes.
- **8-Core NEON SIMD + Futex Pool:** `22.97 ms` (**29.50×** scalar speedup, **11.68 GFLOP/s**) on FP32; `23.28 ms` (**12.67×** speedup, **45.05 MH/s**) on ARX-32.
- **Scientific Precision (`use math`):** `Dual128` AutoDiff $\sqrt{2}$ error `1.926e-34` (`0.014 ms`), Simpson `f128` $\pi$ error `6.200e-22` (`1.22 ms`), Hilbert $H_{12}$ forward error `2.665e-19` (`0.19 ms`).
- **Compiler & Runtime Security Audit:** 5/5 fail-closed gates passed (command injection, path traversal import, `staticExec`, argument injection, malformed SPIR-V & OOM buffer guard).

See [docs/COMPARISON.md](docs/COMPARISON.md), [docs/ZNNLM-Architecture.md](docs/ZNNLM-Architecture.md), and [docs/CLI-REFERENCE.md](docs/CLI-REFERENCE.md) for full technical details.
