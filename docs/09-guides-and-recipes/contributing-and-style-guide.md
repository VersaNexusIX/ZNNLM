# Contributing and Code Style Guide

[Documentation Hub](../README.md) | [Previous: Recipe: Writing Verifiable Financial Code](../09-guides-and-recipes/writing-verifiable-financial-code.md) | [Next: Comptime and Generic Programming](../02-language/comptime-and-generics.md)

**Section:** 09 Guides and Recipes  
**Applies to:** ZNNLM 1.1.0

Engineering standards for contributing to ZNNLM: zero-comment minimal C11/Zig code, strict `-Werror` parity across OS targets, manifest hashing, and documentation hygiene.

## Contribution Standards

1. **Zero Comments in Custom Source Files**: Make intent unmistakable through descriptive function, type, and variable names (`src/driver/*`, `lib/std/znnlm*.zig`, `examples/*.zn`).
2. **Strict Compiler Hygiene**: Every pull request must compile with zero warnings under `-std=c11 -Wall -Wextra -Werror -Wformat=2 -Wshadow -Wundef -Wcast-qual -O2 -D_FORTIFY_SOURCE=2` on Linux, Android (`-D__ANDROID__`), BSD, and `gcc -fanalyzer`.
3. **Documentation Quality**: Write clear, neutral English prose with zero emojis and zero em/en-dashes. Every performance claim must cite reproducible benchmark runs.
4. **Security First**: Any new syntax or stdlib feature must include corresponding negative Red Team regression tests in `.github/workflows/ci.yml`.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
