# use math: Scientific and Exact Math

<p align="center">
  <img src="../../assets/znnlm-stdlib-modules.jpg" alt="ZNNLM Five Installed System Libraries" width="100%">
</p>

[Documentation Hub](../README.md) | [Previous: use sys: System Primitives](../04-standard-library/sys-library.md) | [Next: use gpu: SIMD, ThreadPool, and Vulkan Compute](../04-standard-library/gpu-library.md)

**Section:** 04 Standard Library  
**Applies to:** ZNNLM 1.1.0

Reference for `lib/std/znnlm_math.zig`: fail-closed interval arithmetic, Neumaier compensated summation, quad-precision `f128` solvers, forward-mode automatic differentiation, FFT, and Curve25519.

## Fail-Closed Numerical Primitives

| Primitive | Precision Model | Failure Mode |
| :--- | :--- | :--- |
| `math.Rational` | Exact `i128 / i128` | Rejects zero denominator & overflow |
| `math.IntervalF64` | Directed outward rounding `[lo, hi]` | Rejects `NaN`, division by zero-containing interval, width > tolerance |
| `math.sumF64NeumaierChecked` | Neumaier compensated summation | Rejects non-finite inputs (`NaN`/`Inf`) |
| `math.dotF64CompensatedChecked` | Compensated dot product | Rejects length mismatch or non-finite values |
| `math.solveLinearGaussPivotF64Checked` | Partial pivoting + residual check | Rejects singular matrix or residual > `tol` |
| `math.Dual128` | Quad-precision `f128` forward-mode AD | Exact first derivatives for Newton solvers |
| `math.Complex64` FFT/IFFT | Radix-2 Cooley-Tukey | Power-of-two length verified |

## Example: Catastrophic Cancellation Elimination

Naive IEEE-754 summation of `[1.0, 1e16, 1.0, -1e16]` returns `0.0` (100% error). `math.sumF64NeumaierChecked` returns exact `2.000000`:

```zig
use math

fn main() !void {
    const cancel = [_]f64{ 1.0, 1e16, 1.0, -1e16 };
    const exact_sum = try math.sumF64NeumaierChecked(&cancel);
    ensures(@abs(exact_sum - 2.0) < 1e-12);
    print("sum={d:.6}\n", .{exact_sum});
}
```

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
