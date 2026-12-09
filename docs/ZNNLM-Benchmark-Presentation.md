# ZNNLM 1.1.0 Executive Benchmark Presentation

<p align="center">
  <img src="../assets/znnlm-bench-telemetry.jpg" alt="ZNNLM Benchmark Presentation" width="100%">
</p>

<p align="center">
  <img src="../assets/znnlm-logo.jpg" alt="ZNNLM Monogram" width="96">
</p>

## Test Environment & Methodology

- **Device**: Android ARM64 (Termux), 8-core Snapdragon 665, Qualcomm Adreno (TM) 610 (`INTEGRATED_GPU`, Vulkan API 1.1.128, 48-bit GPU timestamp counter at `52.08 ns/tick`).
- **Offline Policy**: 100% offline execution, zero internet access, zero third-party crates or packages.
- **Compiler Parity**:
  - **ZNNLM 1.1.0**: `-OReleaseSafe -fPIC -fstrip -mcpu=native` (overflow checks, bounds checks, contracts, `PIE`, `NX`, `FULL_RELRO`).
  - **Rust Edition 2024**: `--edition=2024 -C opt-level=3 -C overflow-checks=on -C debug-assertions=on -C target-cpu=native` (`PIE`, `NX`, `FULL_RELRO`).
  - **C11 Baseline**: `gcc -std=c11 -O3 -march=native` (no bounds, overflow, or contract checks).
- **Verification**: Every workload enforces deterministic differential checksums across all implementations.

---

## 1. Enterprise Data Center 6-Workload Suite

```text
Total Wall Time (6 Enterprise Workloads, Lower is Better)
ZNNLM 1.1.0 (ReleaseSafe)   | ####################                | 304.98 ms
C11 -O3 (Unsafe Baseline)   | #########################           | 382.06 ms
Rust Ed. 2024 (ReleaseSafe) | ##################################  | 520.60 ms

Binary Size (Lower is Better)
C11 -O3 (Unsafe)            | #                                   |  18 KB
ZNNLM 1.1.0 (ReleaseSafe)   | ##############                      | 266 KB
Rust Ed. 2024 (ReleaseSafe) | ################################### | 673 KB
```

| ID | Workload | ZNNLM 1.1.0 | C11 `-O3` | Rust Ed. 2024 | ZNNLM vs C11 | ZNNLM vs Rust |
| :--- | :--- | ---: | ---: | ---: | ---: | ---: |
| **DC-01** | KV OLTP (1M ops) | 62.74 ms | 61.78 ms | **58.93 ms** | -1.5% | -6.1% |
| **DC-02** | HTTP Parser (500K req) | **43.55 ms** | 59.81 ms | 68.17 ms | **+37.3%** | **+56.5%** |
| **DC-03** | WAL 16 MB (CRC32C+RLE) | **88.72 ms** | 121.77 ms | 244.14 ms | **+37.3%** | **+175.2%** |
| **DC-04** | OLAP Scan (4M rows) | 31.41 ms | 30.11 ms | **22.31 ms** | -4.1% | -29.0% |
| **DC-05** | Order Book (400K orders) | 28.73 ms | 28.43 ms | **18.68 ms** | -1.0% | -35.0% |
| **DC-06** | Curve25519 + FFT 64K | **49.83 ms** | 80.16 ms | 108.37 ms | **+60.9%** | **+117.5%** |
| **TOTAL** | **All 6 Workloads** | **304.98 ms** | **382.06 ms** | **520.60 ms** | **+25.3%** | **+70.7%** |

---

## 2. Heterogeneous Compute: Adreno 610 Vulkan GPU & 8-Core NEON SIMD

```text
FP32 Nonlinear Map (512K x 64 Iters = 268.4M FLOPs, Higher GFLOP/s is Better)
Adreno 610 Vulkan GPU (ts)  | ################################### | 15.93 GFLOP/s (16.85 ms)
ZNNLM 8-Core NEON SIMD Pool | #########################           | 11.68 GFLOP/s (22.97 ms)
ZNNLM Vulkan Warm Wall      | #####################               |  9.61 GFLOP/s (27.93 ms)
Rust 8-Core Stdlib          | ################                    |  7.43 GFLOP/s (36.14 ms)
CPU Scalar Baseline         | #                                   |  0.40 GFLOP/s (677.78 ms)
```

| Workload | Cold Vulkan Wall | Warm Vulkan Wall | Pure GPU Timestamp | 8-Core NEON SIMD | Verification |
| :--- | ---: | ---: | ---: | ---: | :--- |
| **ARX-32 Small** (2K x 8) | 36.21 ms | 3.37 ms (**10.7x**) | 0.03 ms | 0.08 ms (scalar) | `mismatches=0` |
| **ARX-32 Medium** (64K x 16) | 78.13 ms | 6.29 ms (**12.4x**) | 0.99 ms | **0.80 ms** (82.08 MH/s) | `mismatches=0` |
| **ARX-32 Heavy** (1M x 64) | 169.69 ms | 75.39 ms (**2.25x**) | 57.44 ms | **23.28 ms** (45.05 MH/s) | `mismatches=0` |
| **FP32 Map** (512K x 64) | 99.69 ms | 27.93 ms (**3.57x**) | **16.85 ms** (15.93 GFLOP/s) | **22.97 ms** (11.68 GFLOP/s) | `max_err=1.79e-7` |

---

## 3. Scientific Math & Numerical Precision (`use math`)

| Benchmark | ZNNLM 1.1.0 Accuracy | Runtime | Notes |
| :--- | :--- | ---: | :--- |
| **Exact `Rational` (`i128`)** | `1/3 + 1/6 = 1/2` (0 error) | < 0.01 ms | Auto-reduced via Euclidean GCD |
| **`Dual128` AutoDiff Root** | `sqrt(2)` err `1.926e-34` | **0.014 ms** | Exact analytical derivative in `f128` |
| **Simpson `f128` Integral (Pi)** | err `6.200e-22` | **1.22 ms** | 2,000 panels in quad precision |
| **Hilbert H12 Linear System** | fwd err `2.665e-19`, res `6.206e-35` | **0.19 ms** | Rust `f64` fwd err `3.561e-1` |
| **Complex64 FFT + IFFT 64K** | roundtrip err `2.120e-12` | **15.00 ms** | 65,536-point Radix-2 Cooley-Tukey |
| **Curve25519 (2,000 Fermat)** | `2000/2000 PASS` | **115.19 ms** | Matches independent Python reference |

---

## 4. Infrastructure Defense & Compiler Attack Audit

| Test Vector | Category | ZNNLM 1.1.0 Result | Rust Edition 2024 Result |
| :--- | :--- | :--- | :--- |
| **CA-01** Command Injection (`;echo pwned;`) | Compiler CLI | **PASS (Blocked Fail-Closed)** | N/A |
| **CA-02** Path Traversal Import (`../../../etc/passwd`) | Compiler Import | **PASS (Blocked Fail-Closed)** | PASS (`include_bytes!` blocked) |
| **CA-03** Compile-Time Exec (`staticExec`) | Nim Bridge | **PASS (Blocked Fail-Closed)** | N/A |
| **CA-04** Argument Injection (`-evil.zn`) | Compiler CLI | **PASS (Blocked Fail-Closed)** | N/A |
| **CA-05** Malformed SPIR-V & >256 MB OOM | GPU Runtime | **PASS (Blocked Fail-Closed)** | No built-in GPU runtime |
| **Mass Defense (1M Packets)** | DDoS+WAF+SSRF | **227.30 ms (4.40M pkt/s)** | 227.51 ms (4.40M pkt/s) |
