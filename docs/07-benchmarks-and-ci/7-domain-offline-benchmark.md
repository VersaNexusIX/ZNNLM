# 7-Domain Offline Benchmark Results

<p align="center">
  <img src="../../assets/znnlm-bench-telemetry.jpg" alt="ZNNLM 7-Domain Benchmark Telemetry Monoliths" width="100%">
</p>

[Documentation Hub](../README.md) | [Previous: Benchmark Methodology and Parity Rules](../07-benchmarks-and-ci/methodology.md) | [Next: ServerBreaker Extreme Benchmark (1-Core & 6-Core)](../07-benchmarks-and-ci/serverbreaker-extreme-benchmark.md)

**Section:** 07 Benchmarks and CI  
**Applies to:** ZNNLM 1.1.0

<p align="center">
  <img src="../assets/svg/znnlm-bench-7domain.svg" alt="7-Domain Offline Benchmark Results" width="100%">
</p>

Full verified benchmark comparison across Go, Rust, ZNNLM, Nim, Zig, C, and C++ spanning Enterprise, Security, Data Center, Math, Physics, Pharma, and Bio workloads.

## Verified Hardware Results (Median ms over 3 Runs)

| Language | ENT | SEC | DC | MATH | PHYS | PHARM | BIO | TOTAL (ms) | Parity |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | :--- |
| Go | 13.14 | 7.22 | 57.03 | 27.63 | 132.53 | 58.35 | 2.13 | 298.20 | PASS |
| Rust | 7.44 | 6.03 | 44.17 | 23.03 | 152.91 | 63.47 | 1.70 | 299.14 | PASS |
| **ZNNLM** | **12.47** | **6.06** | **46.40** | **22.76** | **148.37** | **63.32** | **1.66** | **301.03** | **PASS** |
| Nim | 8.89 | 6.18 | 47.15 | 23.62 | 155.17 | 60.92 | 3.02 | 304.99 | PASS |
| Zig | 22.93 | 9.05 | 47.68 | 22.93 | 147.49 | 63.39 | 1.40 | 313.60 | PASS |
| C | 4.68 | 6.11 | 47.08 | 22.87 | 166.69 | 66.61 | 1.68 | 315.65 | PASS |
| C++ | 5.93 | 6.00 | 47.29 | 22.84 | 166.78 | 66.67 | 1.65 | 317.63 | PASS |

## Key Findings

- ZNNLM achieves **#1 in MATH (`22.76 ms`)** and **#3 overall (`301.03 ms`)**, within 0.6% of Rust (`299.14 ms`) and faster than Nim, Zig, C, and C++.
- ZNNLM achieves this speed with active `ReleaseSafe` overflow/bounds checks and formal contracts enabled.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
