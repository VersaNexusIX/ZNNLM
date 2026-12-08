# Runtime Z3 via `use z3`

[Documentation Hub](../README.md) | [Previous: Reading and Fixing Z3 Counterexamples](../03-z3-formal-verification/counterexample-debugging.md) | [Next: Standard Library Overview](../04-standard-library/overview.md)

**Section:** 03 Z3 Formal Verification  
**Applies to:** ZNNLM 1.1.0

Call Z3 directly from running ZNNLM programs using the native `use z3` standard library (`lib/std/znnlm_z3.zig`) for dynamic policy verification, constraint solving, and theorem proving.

## Importing `use z3`

```zig
use z3

fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    const proved = try z3.prove(
        allocator,
        "(declare-const x Int)(declare-const y Int)",
        "(and (> x 0) (> y 0))",
        "(> (+ x y) 1)",
    );
    ensures(proved);
    print("z3_native_solver: proved={}\n", .{proved});
}
```

## Public API (`lib/std/znnlm_z3.zig`)

- `z3.Status`: `enum { sat, unsat, unknown, solver_error }`
- `z3.checkSmt2(allocator, smt2_script) !Status`: Pipes an SMT-LIB2 script to `z3 -in -smt2 -T:5` and parses the verdict safely.
- `z3.prove(allocator, decls, assumption, goal) !bool`: Returns `true` if and only if `(assert (not goal))` is `unsat` under `assumption`.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
