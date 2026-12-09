# Benchmark Methodology and Parity Rules

<p align="center">
  <img src="../../assets/znnlm-bench-telemetry.jpg" alt="ZNNLM Benchmark Methodology" width="100%">
</p>

[Documentation Hub](../README.md) | [Previous: Purple Team Security Audit Playbook](../06-security-and-red-teaming/purple-team-audit-playbook.md) | [Next: 7-Domain Offline Benchmark Results](../07-benchmarks-and-ci/7-domain-offline-benchmark.md)

**Section:** 07 Benchmarks and CI  
**Applies to:** ZNNLM 1.1.0

<p align="center">
  <img src="../assets/svg/znnlm-bench-7domain.svg" alt="Benchmark Methodology and Parity Rules" width="100%">
</p>

How ZNNLM benchmarks are designed for fair, reproducible, 100% offline apples-to-apples comparisons with strict bit-exact output parity.

## Fairness and Integrity Principles

1. **100% Offline Execution**: Zero network calls, zero external package downloads during runs.
2. **Idiomatic Native Optimization per Language**: Each language uses its standard production optimization flags (`-O3` for C/C++, `--release` for Rust, `-OReleaseSafe` / native SIMD for ZNNLM, `-d:release` for Nim, `-OReleaseFast` for Zig, default optimizing compiler for Go).
3. **Bit-Exact Parity Verification**: Every benchmark hashes or compares its full mathematical/cryptographic output state (up to 384-bit exact digests in ServerBreaker). A single 1-bit divergence marks the run `FAIL` regardless of speed.
4. **Median of 3 Runs**: Timing uses monotonic clocks (`CLOCK_MONOTONIC`) and reports median wall-clock milliseconds over 3 consecutive runs to eliminate jitter.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
