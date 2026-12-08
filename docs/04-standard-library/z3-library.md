# use z3: Native SMT Solver API

[Documentation Hub](../README.md) | [Previous: use gfx: Native 2D and 3D Software Renderer](../04-standard-library/gfx-library.md) | [Next: Compiler Pipeline Architecture](../05-architecture/compiler-pipeline.md)

**Section:** 04 Standard Library  
**Applies to:** ZNNLM 1.1.0

Reference for `lib/std/znnlm_z3.zig`: programmatic SMT-LIB2 satisfiability checking and theorem proving from inside `.zn` applications.

## When to Use `use z3` vs. Compile-Time Contracts

- Use **`requires` / `invariant` / `ensures`** for static compile-time proofs of program logic.
- Use **`use z3`** when your application itself needs to solve dynamic user-supplied constraints (scheduling, policy verification, firewall rule auditing, or financial invariant checks at runtime).

## API Summary

```zig
use z3

fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    const status = try z3.checkSmt2(
        allocator,
        "(set-logic QF_LIA)(declare-const a Int)(assert (> a 10))(assert (< a 20))(check-sat)",
    );
    print("status={s}\n", .{@tagName(status)});
}
```

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
