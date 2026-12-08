# Reading and Fixing Z3 Counterexamples

[Documentation Hub](../README.md) | [Previous: Native ZNNLM Library Axioms in Z3](../03-z3-formal-verification/native-library-axioms.md) | [Next: Runtime Z3 via `use z3`](../03-z3-formal-verification/runtime-z3-library.md)

**Section:** 03 Z3 Formal Verification  
**Applies to:** ZNNLM 1.1.0

Step-by-step guide for beginners to read SMT-LIB2 counterexample models printed by ZNNLM and fix the underlying bug or missing precondition.

## Anatomy of a Counterexample

When Z3 finds a violation, ZNNLM runs `(get-model)` and prints the exact variable values that broke your contract:

```text
  ✖ Z3 SMT Solver (counterexample): contract (remaining >= 0) can be violated!
sat
(
  (define-fun balance () Int 100)
  (define-fun transfer () Int 250)
  (define-fun remaining () Int (- 150))
)
```

## Three-Step Fix Process

1. **Read the counterexample values**: Here `balance = 100`, `transfer = 250`, producing `remaining = -150`.
2. **Decide whether it is a logic bug or missing precondition**:
   - If `transfer` is allowed to exceed `balance`, your `invariant(remaining >= 0)` is false and you must guard the subtraction.
   - If `transfer` must never exceed `balance`, add `requires(transfer <= balance);`.
3. **Re-verify**: Run `znnlm verify <file.zn>` to confirm `unsat` (zero counterexamples).

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
