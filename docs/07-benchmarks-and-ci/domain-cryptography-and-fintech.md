# Domain Deep Dive: Cryptography and FinTech

[Documentation Hub](../README.md) | [Previous: ServerBreaker Extreme Benchmark (1-Core & 6-Core)](../07-benchmarks-and-ci/serverbreaker-extreme-benchmark.md) | [Next: Domain Deep Dive: Pharma, Physics, and Math](../07-benchmarks-and-ci/domain-pharma-physics-and-math.md)

**Section:** 07 Benchmarks and CI  
**Applies to:** ZNNLM 1.1.0

Why ZNNLM wins both Cryptography (`747.57 ms`) and FinTech (`90.69 ms`) on 6-core ARM64 while preserving exact bit-level and ledger invariants.

## Cryptography Workload

- Combines register-unrolled 4-limb Curve25519 scalar arithmetic, ARX mixing, and hardware ARM64 `crc32cx` instructions.
- On 6-core ServerBreaker, ZNNLM (`747.57 ms`) beats C (`828.99 ms`), C++ (`830.81 ms`), and Rust (`856.42 ms`) with 384-bit `EXACT` digest parity.

## FinTech Workload

- Models high-precision ledger reconciliation, fee rounding, and invariant-checked balance transfers where a single cent or bit error fails the entire run.
- ZNNLM (`90.69 ms` on 6 cores, `102.00 ms` on 1 core) leads all four languages while Z3 statically proves conservation of balance (`remaining + transfer == balance`) and overflow freedom.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
