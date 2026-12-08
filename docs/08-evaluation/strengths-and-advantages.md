# Strengths and Advantages of ZNNLM

[Documentation Hub](../README.md) | [Previous: CI Pipeline and SHA-256 Manifest Verification](../07-benchmarks-and-ci/ci-and-manifest-verification.md) | [Next: Limitations and Trade-Offs (Honest Assessment)](../08-evaluation/limitations-and-tradeoffs.md)

**Section:** 08 Honest Evaluation  
**Applies to:** ZNNLM 1.1.0

<p align="center">
  <img src="../assets/svg/znnlm-bench-serverbreaker.svg" alt="Strengths and Advantages of ZNNLM" width="100%">
</p>

Evidence-backed analysis of where ZNNLM excels compared to C, C++, Rust, Go, Zig, and Nim.

## Core Strengths

1. **Compile-Time Mathematical Proofs Without External Boilerplate**: `requires`, `invariant`, and `ensures` are proved automatically by Z3 with exact bit-width overflow checks, division-by-zero checks, and native library axioms (`math`, `gfx`, `sys`).
2. **ReleaseSafe Speed Competitive with Rust and Faster Than C/C++**: Verified `4621.69 ms` on 6-core ServerBreaker (winning 4/6 domains) and `301.03 ms` on the 7-domain offline benchmark while keeping safety checks enabled.
3. **Batteries-Included Native System Libraries**: `use sys`, `use math`, `use gpu`, `use gfx`, and `use z3` work offline immediately after `make install` with zero external package manager friction.
4. **Defense-in-Depth Compiler Security**: Blocks 91+ known compile-time and memory-corruption vectors, enforces `PIE` + `Full RELRO` + `NX`, and runs inside OS sandboxes.
5. **First-Class Android ARM64 (Termux) Support**: Native 64-byte `PT_TLS` alignment and SELinux-safe Vulkan GPU compute work out of the box on mobile ARM64 hardware.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
