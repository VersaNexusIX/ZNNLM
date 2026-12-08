# Zig Interoperability

[Documentation Hub](../README.md) | [Previous: Contracts: requires, invariant, and ensures](../02-language/contracts-requires-ensures.md) | [Next: Nim FFI Auto-Bridge](../02-language/nim-ffi-bridge.md)

**Section:** 02 Language Reference  
**Applies to:** ZNNLM 1.1.0

How ZNNLM compiles `.zn` programs through Zig's ReleaseSafe optimizer, how local `.zig` modules are imported safely, and which unsafe Zig builtins are blocked by policy.

## Importing Local Zig Modules

```zig
import zig "examples/zig_math.zig"

fn main() void {
    const out = zig_math.multiplySafe(42, 10);
    ensures(out == 420);
    print("out={d}\n", .{out});
}
```

Every imported `.zig` file is read once into memory and scanned by `znnlm_drv_secscan.c` before staging into a private `0700` directory with `O_NOFOLLOW`.

## Supported Zig Features

- `comptime` evaluation and generic functions
- Explicit SIMD vectors (`@Vector(4, u32)`, `@Vector(4, f32)`, `@Vector(8, f64)`)
- Arbitrary bit-width integers (`u7`, `u19`, `u25`, `i128`, `u128`)
- Builtin safe arithmetic (`@abs`, `@min`, `@max`, `@divTrunc`, `@divFloor`, `@intCast`)

## Policy-Restricted Builtins

To maintain memory safety and sandbox integrity, ZNNLM blocks `@cImport`, `@cInclude`, `@ptrFromInt`, `@intFromPtr`, `@ptrCast`, `@constCast`, `@extern`, `@setRuntimeSafety(false)`, `std.fs`, `std.os`, `std.process`, and `std.c` in user `.zn` code. System capabilities are exposed strictly through audited `use sys`, `use gpu`, `use math`, `use gfx`, and `use z3` libraries.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
