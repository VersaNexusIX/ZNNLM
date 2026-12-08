# Functions and Error Handling

[Documentation Hub](../README.md) | [Previous: Variables, Literals, and Control Flow](../02-language/variables-and-control-flow.md) | [Next: Contracts: requires, invariant, and ensures](../02-language/contracts-requires-ensures.md)

**Section:** 02 Language Reference  
**Applies to:** ZNNLM 1.1.0

How to structure helper functions, propagate errors fail-closed with `try`, and combine error unions with formal contracts.

## Pure Helper Functions

Functions declare explicit parameter and return types:

```zig
fn square(x: i64) i64 {
    return x * x;
}
```

## Error Unions and `try`

ZNNLM does not use hidden exceptions. Any fallible operation returns an error union (`!T`) that the caller must explicitly handle with `try` or `catch`:

```zig
use math

fn main() !void {
    const a = try math.Rational.initChecked(1, 3);
    const b = try math.Rational.initChecked(1, 6);
    const s = try a.addChecked(b);
    ensures(s.num == 1 and s.den == 2);
    print("{d}/{d}\n", .{ s.num, s.den });
}
```

If an error occurs at runtime (such as a singular matrix in `solveLinearGaussPivotF64Checked` or an interval precision violation in `requirePrecision`), `try` aborts cleanly with a non-zero exit status rather than silently propagating `NaN` or corrupt values.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
