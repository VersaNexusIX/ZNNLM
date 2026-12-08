# Explicit SIMD Vector Programming

[Documentation Hub](../README.md) | [Previous: Comptime and Generic Programming](../02-language/comptime-and-generics.md) | [Next: Z3 Strict Mode vs. Relaxed Mode](../03-z3-formal-verification/strict-vs-relaxed-mode.md)

**Section:** 02 Language Reference  
**Applies to:** ZNNLM 1.1.0

Write portable 4-wide and 8-wide SIMD kernels in ZNNLM that map directly to ARM64 NEON and x86_64 AVX2 registers.

## Vector Types

ZNNLM supports explicit SIMD vectors (`@Vector(4, u32)`, `@Vector(4, f32)`, `@Vector(4, f64)`):

```zig
fn dot4(a: @Vector(4, f64), b: @Vector(4, f64)) f64 {
    return @reduce(.Add, a * b);
}
```

## Pairing SIMD with the Futex ThreadPool

Combine `@Vector` inner loops with `gpu.ThreadPool` to saturate all physical CPU cores with 0% idle spin overhead.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
