# ZNNLM 1.1.0 Benchmark & Comparison Report

All measurements were executed offline on **Android ARM64 (Termux, 8-core Snapdragon 665, Qualcomm Adreno 610 Vulkan 1.1.128)** with zero external packages and 100% differential output verification.

## 1. Enterprise Data Center 3-Way Showdown (ZNNLM vs C11 vs Rust)

- **ZNNLM 1.1.0**: `-OReleaseSafe -fPIC -fstrip -mcpu=native` (`use sys`, `use gpu`, `use math`)
- **C11 Baseline**: `gcc -std=c11 -O3 -march=native` (no bounds, overflow, or contract checks)
- **Rust Edition 2024**: `rustc --edition=2024 -C opt-level=3 -C overflow-checks=on -C debug-assertions=on -C target-cpu=native`

| Metric / Workload | ZNNLM 1.1.0 (`ReleaseSafe`) | C11 `-O3` (`Unsafe`) | Rust Edition 2024 (`ReleaseSafe`) |
| :--- | ---: | ---: | ---: |
| **Binary Size** | **266 KB** (273,080 B) | 18 KB (19,304 B) | 673 KB (689,280 B) |
| **ELF Hardening** | `PIE · NX · FULL_RELRO` | `PIE · NX · FULL_RELRO` | `PIE · NX · FULL_RELRO` |
| **DC-01** KV OLTP (1M ops) | 62.74 ms (15.94 Mops/s) | 61.78 ms (16.19 Mops/s) | **58.93 ms** (16.97 Mops/s) |
| **DC-02** HTTP Parser (500K req) | **43.55 ms** (522.4 MB/s) | 59.81 ms (380.4 MB/s) | 68.17 ms (333.7 MB/s) |
| **DC-03** WAL 16 MB (CRC32C+RLE) | **88.72 ms** (189.1 MB/s) | 121.77 ms (137.8 MB/s) | 244.14 ms (68.7 MB/s) |
| **DC-04** OLAP Scan (4M rows) | 31.41 ms (127.3 Mrow/s) | 30.11 ms (132.8 Mrow/s) | **22.31 ms** (179.3 Mrow/s) |
| **DC-05** Order Book (400K) | 28.73 ms (`p99 = 1302 ns`) | 28.43 ms (`p99 = 1250 ns`) | **18.68 ms** (`p99 = 781 ns`) |
| **DC-06** Curve25519 + FFT 64K | **49.83 ms** (`err = 2.12e-12`) | 80.16 ms (`err = 2.14e-12`) | 108.37 ms (`err = 2.12e-12`) |
| **TOTAL (6 Workloads)** | **304.98 ms** | 382.06 ms (+25.3% slower) | 520.60 ms (+70.7% slower) |

## 2. Heterogeneous GPU (Adreno 610 Vulkan) & 8-Core NEON SIMD

| Workload | CPU Scalar | ZNNLM 8-Core SIMD + Futex Pool | ZNNLM Warm Vulkan GPU (Wall) | ZNNLM Vulkan GPU Timestamp | Verification |
| :--- | ---: | ---: | ---: | ---: | :--- |
| **ARX-32 Medium** (64K×16) | 3.80 ms | **0.80 ms** (82.08 MH/s, 4.76×) | 7.59 ms | 0.99 ms | `mismatches = 0` |
| **ARX-32 Heavy** (1M×64) | 294.85 ms | **23.28 ms** (45.05 MH/s, 12.67×) | 76.70 ms | 57.44 ms | `mismatches = 0` |
| **FP32 Nonlinear Map** (512K×64) | 677.78 ms | **22.97 ms** (11.68 GFLOP/s, 29.50×) | 27.93 ms (9.61 GFLOP/s) | **16.85 ms** (**15.93 GFLOP/s**) | `max_err = 1.79e-7` |

## 3. Scientific Mathematics (`use math`)

| Benchmark | ZNNLM 1.1.0 Precision & Result | Runtime | Rust Stdlib Baseline |
| :--- | :--- | ---: | :--- |
| **Exact `Rational` (`i128`)** | `1/3 + 1/6 = 1/2` (exact) | < 0.01 ms | No built-in rational type |
| **`Dual128` AutoDiff Root** | $\sqrt{2}$ error `1.926e-34` | **0.014 ms** | No built-in autodiff / `f128` |
| **Simpson `f128` Integral ($\pi$)** | error `6.200e-22` | **1.22 ms** | `f64` precision limit (`~1e-16`) |
| **Hilbert $H_{12}$ Linear System** | forward error **`2.665e-19`** (`f128`) | **0.19 ms** | `f64` forward error `3.561e-1` |
| **`Complex64` FFT + IFFT 64K** | roundtrip error `2.120e-12` | **15.00 ms** | No built-in FFT |

## 4. Mass Infrastructure Defense & Compiler Security Audit

- **1,000,000-Packet Defense Suite (DDoS 500K + WAF 300K + SSRF 200K):** ZNNLM **227.30 ms (4,399,526 pkt/s)** vs Rust 227.51 ms (4,395,433 pkt/s), with DDoS rate-limiter 33.2% faster (`7.47 ms` vs `9.95 ms`).
- **Compiler & Runtime Security Gates (5/5 PASS):** Command injection, path traversal import, compile-time `staticExec`, leading-dash argument injection, and malformed SPIR-V / >256 MB OOM buffer allocation are all rejected fail-closed.
