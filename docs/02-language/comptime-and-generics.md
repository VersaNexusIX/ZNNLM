# Comptime and Generic Programming

[Documentation Hub](../README.md) | [Previous: Contributing and Code Style Guide](../09-guides-and-recipes/contributing-and-style-guide.md) | [Next: Explicit SIMD Vector Programming](../02-language/simd-vectors-guide.md)

**Section:** 02 Language Reference  
**Applies to:** ZNNLM 1.1.0

How compile-time execution (`comptime`) enables zero-overhead generic data structures, static matrix dimensions, and specialized numerical kernels in ZNNLM.

## Static Matrix Dimensions

`use math` leverages compile-time dimension parameters so matrix sizes are validated at compile time with zero heap overhead:

```zig
use math

fn main() !void {
    const mat_a = [3][3]f64{
        .{ 4.0, 1.0, 2.0 },
        .{ 3.0, 5.0, 1.0 },
        .{ 1.0, 1.0, 3.0 },
    };
    const vec_b = [3]f64{ 4.0, 7.0, 3.0 };
    const sol = try math.solveLinearGaussPivotF64Checked(3, mat_a, vec_b, 1e-12);
    ensures(@abs(sol[0] - 0.5) < 1e-12);
    print("x0={d:.6}\n", .{sol[0]});
}
```

## Guardrails

To prevent compile-time denial-of-service, `@setEvalBranchQuota` is restricted by `znnlm_drv_secscan.c`.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
