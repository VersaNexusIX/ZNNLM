# ServerBreaker Extreme Benchmark (1-Core & 6-Core)

<p align="center">
  <img src="../../assets/znnlm-bench-telemetry.jpg" alt="ZNNLM ServerBreaker Extreme Benchmark Telemetry" width="100%">
</p>

[Documentation Hub](../README.md) | [Previous: 7-Domain Offline Benchmark Results](../07-benchmarks-and-ci/7-domain-offline-benchmark.md) | [Next: Domain Deep Dive: Cryptography and FinTech](../07-benchmarks-and-ci/domain-cryptography-and-fintech.md)

**Section:** 07 Benchmarks and CI  
**Applies to:** ZNNLM 1.1.0

<p align="center">
  <img src="../assets/svg/znnlm-bench-serverbreaker.svg" alt="ServerBreaker Extreme Benchmark (1-Core & 6-Core)" width="100%">
</p>

Verified 1-core and 6-core ARM64 Termux results on the ServerBreaker Extreme 6-domain suite with 384-bit exact bit-parity verification.

## Table 1: 1-Core Execution (Median ms over 3 Runs)

| Language | CRYPTO | MATH | PHARMA | DC | FINTECH | PHYS | TOTAL (ms) | Status |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | :--- |
| Rust | 863.52 | 184.19 | 1597.87 | 340.89 | 110.19 | 4573.44 | 7682.43 | EXACT |
| **ZNNLM** | **885.94** | **368.89** | **1548.35** | **312.23** | **102.00** | **7736.61** | **10536.04** | **EXACT** |
| C | 1122.77 | 388.95 | 2091.14 | 459.50 | 137.22 | 8712.82 | 12574.39 | EXACT |
| C++ | 984.45 | 360.62 | 1831.14 | 521.03 | 119.76 | 8614.88 | 12674.47 | EXACT |

## Table 2: 6-Core Parallel Execution (Median ms over 3 Runs)

| Language | CRYPTO | MATH | PHARMA | DC | FINTECH | PHYS | TOTAL (ms) | Status |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | :--- |
| Rust | 856.42 | 182.14 | 499.08 | 107.09 | 106.47 | 2838.82 | 4594.00 | EXACT |
| **ZNNLM** | **747.57** | **295.33** | **484.83** | **86.42** | **90.69** | **2923.68** | **4621.69** | **EXACT** |
| C++ | 830.81 | 287.30 | 627.91 | 119.97 | 99.10 | 3681.25 | 5669.70 | EXACT |
| C | 828.99 | 290.71 | 679.84 | 139.94 | 102.52 | 3941.59 | 5951.58 | EXACT |

## Analysis

On 6 cores, ZNNLM wins **4 of 6 extreme domains** (`CRYPTO`, `PHARMA`, `DC`, `FINTECH`), tracks within **0.6%** of Rust overall (`4621.69 ms` vs `4594.00 ms`), and outperforms C++ by **22.7%** and C by **28.8%**.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
