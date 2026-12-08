# Native ZNNLM Library Axioms in Z3

[Documentation Hub](../README.md) | [Previous: Overflow and Division-by-Zero Proofs](../03-z3-formal-verification/overflow-and-divzero-proofs.md) | [Next: Reading and Fixing Z3 Counterexamples](../03-z3-formal-verification/counterexample-debugging.md)

**Section:** 03 Z3 Formal Verification  
**Applies to:** ZNNLM 1.1.0

<p align="center">
  <img src="../assets/svg/znnlm-z3-verification-flow.svg" alt="Native ZNNLM Library Axioms in Z3" width="100%">
</p>

How Z3 connects natively to ZNNLM's own standard libraries (`math`, `gfx`, `sys`) so library preconditions and mathematical postconditions are verified with zero false positives and zero false negatives.

## Built-In Native Library Contracts

`src/driver/znnlm_drv_z3.c` embeds formal axioms for ZNNLM's installed system libraries:

| Library Call | Compile-Time Z3 Obligation / Axiom |
| :--- | :--- |
| `math.sumF64NeumaierChecked(&arr)` | Computes exact rational sum of array literal `arr` and binds result so `ensures(@abs(sum - expected) < tol)` is mathematically proved |
| `math.IntervalF64.fromScalarChecked(x)` | Binds exact real scalar `x` into Z3 |
| `math.IntervalF64.divChecked(a, b)` | Proves `b != 0.0` and binds `(/ a b)` |
| `math.Rational.init(num, den)` / `initChecked` | Proves `den != 0` |
| `math.solveLinearGaussPivotF64Checked(dim, ..., tol)` | Proves `dim > 0` and `tol > 0.0` |
| `gfx.Canvas.init(w, h, ...)` | Proves `w > 0`, `h > 0`, `w <= 4096`, `h <= 4096` |
| `gfx.Color.rgb(r, g, b)` | Proves `0 <= r, g, b <= 255` |
| `gfx.Color.fromFloat(r, g, b)` | Proves `0.0 <= r, g, b <= 1.0` |

## Why This Eliminates Both False Positives and False Negatives

In `examples/render_and_extreme_math.zn`:

```zig
const cancel = [_]f64{ 1.0, 1e16, 1.0, -1e16 };
const exact_sum = try math.sumF64NeumaierChecked(&cancel);
ensures(@abs(exact_sum - 2.0) < 1e-12);
```

Because Z3 parses `cancel` into exact rational arithmetic (`1 + 10^16 + 1 - 10^16 = 2`), Z3 proves `ensures(@abs(exact_sum - 2.0) < 1e-12)` as `unsat`. If you change `2.0` to `2.1`, Z3 immediately rejects the build with a counterexample.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
