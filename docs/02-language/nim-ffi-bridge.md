# Nim FFI Auto-Bridge

[Documentation Hub](../README.md) | [Previous: Zig Interoperability](../02-language/zig-interop.md) | [Next: Migration Guide: 1.0.x to 1.1.0](../02-language/migration-guide.md)

**Section:** 02 Language Reference  
**Applies to:** ZNNLM 1.1.0

How ZNNLM automatically parses exported Nim procedures, wraps them in a safe C ABI layer, compiles them in parallel with Zig, and enforces Nim security policies.

## Importing a Nim Module

Given `examples/nim_math.nim`:

```nim
proc addSafe*(a: int64, b: int64): int64 =
  result = a + b
```

Import and call it directly from `.zn`:

```zig
import "examples/nim_math.nim" as nim_math

fn main() void {
    const sum = nim_math.addSafe(40, 2);
    ensures(sum == 42);
    print("sum={d}\n", .{sum});
}
```

## How the Bridge Works Internally

1. `znnlm_drv_secscan.c` scans the `.nim` file for forbidden pragmas (`exportc`, `codegenDecl`, `emit`, `define: danger`), unsafe memory primitives (`cast`, `copyMem`, `allocImpl`, `unsafeNew`), and OS access (`import os`, `staticExec`).
2. `znnlm_drv_nim.c` parses exported `proc name*(...)` signatures and generates a hardened wrapper (`<alias>_safe.nim`) with deterministic ORC memory management and prefixed `NimMain` initialization.
3. The driver runs Nim compilation concurrently alongside Zig compilation and links the static object into the final hardened ELF binary.

## Strict Type Mapping

| Nim Type | Mapped ZNNLM/Zig ABI Type |
| :--- | :--- |
| `int64` | `i64` |
| `int32` | `i32` |
| `uint64` | `u64` |
| `float64` | `f64` |
| `bool` | `bool` |

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
