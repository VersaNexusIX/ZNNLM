# Limitations and Trade-Offs (Honest Assessment)

[Documentation Hub](../README.md) | [Previous: Strengths and Advantages of ZNNLM](../08-evaluation/strengths-and-advantages.md) | [Next: Language Comparison Matrix](../08-evaluation/language-comparison-matrix.md)

**Section:** 08 Honest Evaluation  
**Applies to:** ZNNLM 1.1.0

Transparent engineering evaluation of ZNNLM's current limitations, trade-offs, and situations where another language is a better fit.

## Known Limitations

1. **Ecosystem Size**: Unlike Rust (crates.io) or Go, ZNNLM does not yet have a large third-party package registry. It relies on its five audited native libraries plus local Zig/Nim modules.
2. **Z3 Nonlinear Decidability Limits**: While Z3 handles linear and many nonlinear integer/real contracts cleanly, deeply nested loops or transcendental functions (`sin`, `exp`, `sqrt`) cannot always be proved statically and are deferred to runtime guards.
3. **Strict Sandbox Restrictions**: Because `std.fs`, `std.os`, `@cImport`, and raw pointer casts are blocked by security policy, ZNNLM is intentionally unsuitable for writing OS kernels, raw device drivers, or arbitrary C library wrappers directly in `.zn`.
4. **Embedded Single-Binary Compile Time**: Optional `make unified` (`EMBED_ZIG=1`) compiles a 242 MB generated `zig1.c` file, which takes ~43-94 seconds on first build (default `make` with `EMBED_ZIG=0` takes ~1.7 seconds).
5. **In-Tree Nim Bootstrap**: `nim_core/` contains `.nim` sources without pre-generated `csources_v2`, so building Nim from source requires either a host package manager or network access to fetch `csources_v2`.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
