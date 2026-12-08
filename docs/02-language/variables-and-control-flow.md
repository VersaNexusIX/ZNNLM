# Variables, Literals, and Control Flow

[Documentation Hub](../README.md) | [Previous: Types, Bit-Widths, and Memory Safety](../02-language/types-and-memory.md) | [Next: Functions and Error Handling](../02-language/functions-and-errors.md)

**Section:** 02 Language Reference  
**Applies to:** ZNNLM 1.1.0

Practical guide to immutable `const` vs. mutable `var` bindings, numeric literals (decimal, hex, binary, octal, scientific), loops, and conditional expressions.

## Immutable and Mutable Bindings

Prefer `const` by default. Use `var` only when state mutates across iterations:

```zig
fn main() void {
    const limit: i64 = 10;
    var total: i64 = 0;
    for (0..limit) |i| {
        total += @as(i64, @intCast(i));
        invariant(total >= 0);
    }
    print("total={d}\n", .{total});
}
```

## Numeric Literals

ZNNLM supports readable underscore separators across all bases, all of which are understood by both the compiler and Z3:

- Decimal: `1_000_000`
- Hexadecimal: `0xDEAD_BEEF`
- Binary: `0b0000_1111`
- Octal: `0o755`
- Scientific notation: `1e-12`, `1e16`, `2.5e6`

## Conditional Expressions

ZNNLM supports both `if` statements and inline `if (cond) a else b` expressions, which Z3 translates directly to SMT-LIB2 `(ite cond a b)`:

```zig
const ratio: i64 = 47;
const clamped: i64 = if (ratio > 10) ratio else 10;
ensures(clamped >= 10);
```

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
