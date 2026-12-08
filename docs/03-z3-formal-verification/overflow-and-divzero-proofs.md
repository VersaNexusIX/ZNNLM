# Overflow and Division-by-Zero Proofs

[Documentation Hub](../README.md) | [Previous: SMT-LIB2 Translation Rules](../03-z3-formal-verification/smt-lib2-translation.md) | [Next: Native ZNNLM Library Axioms in Z3](../03-z3-formal-verification/native-library-axioms.md)

**Section:** 03 Z3 Formal Verification  
**Applies to:** ZNNLM 1.1.0

How ZNNLM automatically synthesizes overflow, underflow, and division-by-zero proof obligations for every typed integer binding without requiring manual annotations.

## Automatic Bit-Width Overflow Verification

Whenever a typed integer binding contains `+`, `-`, `*`, or `<<`, ZNNLM generates an automatic out-of-range negation query using the variable's exact type bounds:

- `u8`: asserts `(or (< expr 0) (> expr 255))` must be `unsat`
- `i32`: asserts `(or (< expr (- 2147483648)) (> expr 2147483647))` must be `unsat`
- `i64`: asserts `(or (< expr (- 9223372036854775808)) (> expr 9223372036854775807))` must be `unsat`

Example caught at compile time before linking:

```zig
fn main() void {
    const a: u8 = 200;
    const b: u8 = 100;
    const c: u8 = a + b;
    print("{d}\n", .{c});
}
```

Z3 immediately rejects `c = a + b` with:
`Z3 SMT Solver (overflow): 'c = a + b' violates 8-bit unsigned bounds!`

## Automatic Division and Modulo-by-Zero Proofs

For every `/` or `%` expression, ZNNLM extracts the divisor `rhs` and asserts `(= rhs 0)` under all active preconditions. If Z3 returns `sat`, compilation halts with:
`Z3 SMT Solver (division by zero): divisor '...' can be 0!`

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
