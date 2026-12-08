# Syntax and Unified Grammar

[Documentation Hub](../README.md) | [Previous: Troubleshooting Guide](../01-getting-started/troubleshooting.md) | [Next: Types, Bit-Widths, and Memory Safety](../02-language/types-and-memory.md)

**Section:** 02 Language Reference  
**Applies to:** ZNNLM 1.1.0

<p align="center">
  <img src="../assets/svg/znnlm-architecture-flow.svg" alt="Syntax and Unified Grammar" width="100%">
</p>

Complete beginner-to-expert reference for ZNNLM 1.1.0 unified grammar, covering module imports, aliases, function signatures, contract blocks, and implicit prelude printing.

## Design Philosophy

ZNNLM 1.1.0 unifies Zig's explicit systems syntax with Nim-inspired readability and contract keywords. Every `.zn` file is valid, deterministic, and statically checked before code generation.

## Module Imports (`use` and `import`)

```zig
use math, sys
use gfx as g
import "helpers/crypto.nim" as crypto
import zig "helpers/vec.zig"
```

- `use <mod>`: Imports one or more installed native system libraries (`sys`, `math`, `gpu`, `gfx`, `z3`).
- `use <mod> as <alias>`: Binds a native library to a shorter local alias.
- `import "<path>.nim" as <alias>`: Compiles and bridges a Nim module concurrently with automatic C ABI wrapping.
- `import zig "<path>.zig"`: Imports a local Zig module after security scanning.

## Entry Point (`fn main`)

ZNNLM accepts concise `fn main() void` or `fn main() !void` (as well as legacy `pub fn main() void` for backward compatibility):

```zig
fn main() !void {
    print("Hello from ZNNLM 1.1.0\n", .{});
}
```

## Implicit Prelude

`print(fmt, args)` is automatically bound to buffered stderr/debug output so small programs do not require `const std = @import("std");` boilerplate.

## Formal Contract Statements

- `requires(cond);`: Precondition assumed before subsequent logic and verified satisfiable by Z3.
- `invariant(cond);`: Loop or state invariant verified by Z3 and enforced at runtime.
- `ensures(cond);`: Postcondition proved by Z3 against all prior bindings and preconditions.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
