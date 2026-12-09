# Z3 SMT Solver Overview

<p align="center">
  <img src="../../assets/znnlm-z3-soundness.jpg" alt="ZNNLM Z3 Formal Verification Lattice" width="100%">
</p>

[Documentation Hub](../README.md) | [Previous: Migration Guide: 1.0.x to 1.1.0](../02-language/migration-guide.md) | [Next: SMT-LIB2 Translation Rules](../03-z3-formal-verification/smt-lib2-translation.md)

**Section:** 03 Z3 Formal Verification  
**Applies to:** ZNNLM 1.1.0

<p align="center">
  <img src="../assets/svg/znnlm-z3-verification-flow.svg" alt="Z3 SMT Solver Overview" width="100%">
</p>

Understand how ZNNLM integrates Microsoft's Z3 Theorem Prover natively into the compilation pipeline to prove program correctness mathematically before a single instruction runs.

## Why Formal Verification Matters

Unit tests only check the specific inputs you remember to write. An SMT (Satisfiability Modulo Theories) solver like Z3 searches the **entire mathematical domain** of your types to prove that **no counterexample exists**.

## Proof by Refutation

To prove a contract `C` (such as `invariant(remaining >= 0)` or `ensures(ratio == 47)`), ZNNLM asks Z3:

```lisp
(set-logic ALL)
; declarations, exact type bounds, and requires(...) assumptions
(assert (not C))
(check-sat)
```

- **`unsat`**: There is NO assignment of variables that makes `(not C)` true. Therefore `C` is **mathematically proved**.
- **`sat`**: Z3 found a concrete counterexample that violates `C`. ZNNLM appends `(get-model)`, prints the exact violating values, and aborts compilation fail-closed.
- **`unknown`**: In default strict mode, ZNNLM rejects inconclusive results rather than silently assuming safety. Set `ZNNLM_Z3_RELAXED=1` only if you intentionally want to defer undecidable nonlinear goals to runtime guards.

## Running Z3 Standalone

```bash
znnlm verify examples/z3_strict_suite.zn
```

Z3 also runs automatically during `znnlm run` and `znnlm build` whenever `z3` is installed.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
