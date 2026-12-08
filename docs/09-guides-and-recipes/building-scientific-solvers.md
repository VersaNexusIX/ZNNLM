# Recipe: Building Fail-Closed Scientific Solvers

[Documentation Hub](../README.md) | [Previous: Production Readiness Checklist](../08-evaluation/production-readiness-checklist.md) | [Next: Recipe: Building 3D Terminal Renderers](../09-guides-and-recipes/building-3d-terminal-renderers.md)

**Section:** 09 Guides and Recipes  
**Applies to:** ZNNLM 1.1.0

Practical recipe for combining `use math` (`IntervalF64`, `solveLinearGaussPivotF64Checked`, `sumF64NeumaierChecked`) with Z3 contracts to build zero-drift scientific tools.

## Complete Verified Solver Recipe

```zig
use math, sys

fn main() !void {
    const t0 = sys.nowMs();
    const a_iv = try math.IntervalF64.fromScalarChecked(1.0);
    const b_iv = try math.IntervalF64.fromScalarChecked(3.0);
    const q_iv = try math.IntervalF64.divChecked(a_iv, b_iv);
    try q_iv.requirePrecision(1e-14);
    ensures(q_iv.width() <= 1e-14);

    const cancel = [_]f64{ 1.0, 1e16, 1.0, -1e16 };
    const exact_sum = try math.sumF64NeumaierChecked(&cancel);
    ensures(@abs(exact_sum - 2.0) < 1e-12);

    print("mid={d:.15} sum={d:.6} elapsed={d:.3} ms\n", .{ q_iv.midpoint(), exact_sum, sys.nowMs() - t0 });
}
```

Run `znnlm verify` first to prove divisor non-zero safety and exact rational summation before compiling.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
