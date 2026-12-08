# Migration Guide: 1.0.x to 1.1.0

[Documentation Hub](../README.md) | [Previous: Nim FFI Auto-Bridge](../02-language/nim-ffi-bridge.md) | [Next: Z3 SMT Solver Overview](../03-z3-formal-verification/z3-overview.md)

**Section:** 02 Language Reference  
**Applies to:** ZNNLM 1.1.0

Upgrade existing ZNNLM 1.0.x programs to 1.1.0 unified grammar, Z3 formal verification, and the five installed standard libraries without breaking backward compatibility.

## Backward Compatibility Guarantee

Existing ZNNLM 1.0.x programs using `pub fn main() void`, `import nim "file.nim"`, and `std.debug.print(...)` continue to compile cleanly under ZNNLM 1.1.0.

## Recommended Modernizations

| 1.0.x Pattern | 1.1.0 Unified Pattern | Benefit |
| :--- | :--- | :--- |
| `pub fn main() void` | `fn main() void` | Cleaner entry point |
| `std.debug.print(...)` | `print(...)` | Zero boilerplate prelude |
| Separate `use math` + `use sys` lines | `use math, sys` | Multi-module single-line import |
| `import nim "a.nim"` | `import "a.nim" as a` | Consistent alias syntax |
| Runtime-only checks | `requires` + `invariant` + `ensures` + `znnlm verify` | Compile-time Z3 mathematical proof |

## Checking Migrated Files

```bash
znnlm verify my_app.zn
znnlm check my_app.zn
znnlm run my_app.zn
```

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
