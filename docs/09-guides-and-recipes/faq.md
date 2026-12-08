# Frequently Asked Questions (FAQ)

[Documentation Hub](../README.md) | [Previous: Architecture Roadmap (1.1.0 to 2.0)](../08-evaluation/roadmap-and-vision.md)

**Section:** 09 Guides and Recipes  
**Applies to:** ZNNLM 1.1.0

Concise answers to the most common questions from newcomers and experienced systems engineers evaluating ZNNLM.

## Frequently Asked Questions

**Does ZNNLM require Zig or Nim to run?**  
No. Standalone `.zn` programs compile via the built-in native C11 backend when Zig is absent. Installing Zig unlocks full SIMD, `use math`, `use gpu`, `use gfx`, and `use z3`; installing Nim unlocks `.nim` FFI bridges. `make install` installs missing tools automatically.

**Is Z3 verification actually used or just cosmetic?**  
Z3 is executed on real SMT-LIB2 `(set-logic ALL)` files generated from your code, proving contracts, exact bit-width overflow freedom, division-by-zero safety, and native library axioms. Any counterexample aborts compilation fail-closed.

**Why did ZNNLM beat C and C++ on the 6-core ServerBreaker benchmark?**  
ZNNLM combines explicit SIMD, zero-idle Futex thread pooling, hardware ARM64 CRC32C, and Zig's LLVM `-OReleaseSafe` backend with native CPU tuning, avoiding locking and allocation overhead common in naive C/C++ implementations.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
