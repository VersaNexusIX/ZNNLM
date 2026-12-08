# Types, Bit-Widths, and Memory Safety

[Documentation Hub](../README.md) | [Previous: Syntax and Unified Grammar](../02-language/syntax-and-grammar.md) | [Next: Variables, Literals, and Control Flow](../02-language/variables-and-control-flow.md)

**Section:** 02 Language Reference  
**Applies to:** ZNNLM 1.1.0

Learn how ZNNLM models exact integer bit-widths, IEEE-754 floating-point types, stack vs. heap allocation, and deterministic memory safety without a tracing garbage collector.

## Primitive Scalar Types

| ZNNLM Type | Domain | Z3 SMT Sort | Overflow Behavior |
| :--- | :--- | :--- | :--- |
| `i8` | `-128` to `127` | `Int` (bounded) | Proved at compile time + runtime trap |
| `i16` | `-32768` to `32767` | `Int` (bounded) | Proved at compile time + runtime trap |
| `i32` | `-2^31` to `2^31 - 1` | `Int` (bounded) | Proved at compile time + runtime trap |
| `i64` / `isize` | `-2^63` to `2^63 - 1` | `Int` (bounded) | Proved at compile time + runtime trap |
| `u8` | `0` to `255` | `Int` (bounded) | Proved at compile time + runtime trap |
| `u16` | `0` to `65535` | `Int` (bounded) | Proved at compile time + runtime trap |
| `u32` | `0` to `2^32 - 1` | `Int` (bounded) | Proved at compile time + runtime trap |
| `u64` / `usize` | `0` to `2^64 - 1` | `Int` (bounded) | Proved at compile time + runtime trap |
| `f32`, `f64` | IEEE-754 binary32/64 | `Real` (exact rational) | Checked via `math.IntervalF64` / `NaN` guards |
| `f128` | IEEE-754 binary128 | Quad precision | Supported natively in `use math` |
| `bool` | `true`, `false` | `Bool` | Exact boolean logic |

## Arbitrary Bit-Width Integers

For protocol packing and cryptography, ZNNLM inherits Zig's arbitrary bit-width integers (`u7`, `u13`, `u19`, `u25`, `u128`, `u256`), demonstrated in `examples/impossible_znnlm.zn`.

## Memory Safety Guarantees

- **No raw pointer forgery**: `@ptrFromInt`, `@intFromPtr`, `@ptrCast`, `@constCast`, `@bitCast` to pointers, and untagged unions are blocked by `znnlm_drv_secscan.c`.
- **Bounded allocations**: `use sys` enforces a 256 MB `MAX_SAFE_ALLOC_BYTES` ceiling to prevent OOM denial-of-service.
- **Zero GC pauses**: Memory is managed deterministically via stack frames, fixed buffers, or explicit allocators (`GeneralPurposeAllocator` with `defer`).

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
