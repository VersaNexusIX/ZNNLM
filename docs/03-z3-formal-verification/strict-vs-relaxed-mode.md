# Z3 Strict Mode vs. Relaxed Mode

[Documentation Hub](../README.md) | [Previous: Explicit SIMD Vector Programming](../02-language/simd-vectors-guide.md) | [Next: Vulkan SPIR-V Compute Pipeline Guide](../04-standard-library/vulkan-compute-shaders.md)

**Section:** 03 Z3 Formal Verification  
**Applies to:** ZNNLM 1.1.0

Understand ZNNLM's default fail-closed Z3 verification policy and when to use `ZNNLM_Z3_RELAXED=1` for nonlinear research prototypes.

## Mode Comparison

| Behavior | Default (Strict Fail-Closed) | `ZNNLM_Z3_RELAXED=1` |
| :--- | :--- | :--- |
| `unsat` (Proved) | Pass | Pass |
| `sat` (Counterexample) | **Reject** (prints model) | **Reject** (prints model) |
| `unknown` / Timeout | **Reject** | Defer to runtime contract guard |
| Solver Crash / Error | **Reject** | Defer to runtime contract guard |

Notice that a proven counterexample (`sat`) is **always** rejected in both modes.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
