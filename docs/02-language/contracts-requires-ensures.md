# Contracts: requires, invariant, and ensures

[Documentation Hub](../README.md) | [Previous: Functions and Error Handling](../02-language/functions-and-errors.md) | [Next: Zig Interoperability](../02-language/zig-interop.md)

**Section:** 02 Language Reference  
**Applies to:** ZNNLM 1.1.0

<p align="center">
  <img src="../assets/svg/znnlm-z3-verification-flow.svg" alt="Contracts: requires, invariant, and ensures" width="100%">
</p>

Master Design-by-Contract in ZNNLM: how `requires`, `invariant`, and `ensures` work together at compile time via Z3 and at runtime via ReleaseSafe traps.

## Dual-Layer Contract Enforcement

Every contract in ZNNLM is enforced twice:

1. **Compile Time (Z3 SMT Solver)**: Proves the contract mathematically across its domain before any binary is linked.
2. **Runtime (ReleaseSafe Guard)**: Compiles into an active runtime check so dynamic values from external inputs or FFI can never bypass invariants.

## Semantics of Each Keyword

| Keyword | Compile-Time Z3 Check | Runtime Behavior |
| :--- | :--- | :--- |
| `requires(P)` | Asserts `P` is satisfiable (`sat`), then adds `P` as an axiom for later proofs | Traps immediately if `P` evaluates to `false` |
| `invariant(I)` | Asserts `(not I)` is `unsat` under all prior bindings and `requires` | Traps immediately if `I` evaluates to `false` |
| `ensures(Q)` | Asserts `(not Q)` is `unsat` under all prior bindings and `requires` | Traps immediately if `Q` evaluates to `false` |

## Complete Financial Transfer Example

```zig
fn main() void {
    const balance: i64 = 10000;
    const transfer: i64 = 2500;
    requires(balance >= 0);
    requires(transfer > 0);
    requires(transfer <= balance);

    const remaining: i64 = balance - transfer;
    invariant(remaining >= 0);
    ensures(remaining + transfer == balance);

    print("remaining={d}\n", .{remaining});
}
```

Both `remaining >= 0` and `remaining + transfer == balance` are proved `unsat` (zero counterexamples) by Z3, and `balance - transfer` is simultaneously proved free of 64-bit signed overflow.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
