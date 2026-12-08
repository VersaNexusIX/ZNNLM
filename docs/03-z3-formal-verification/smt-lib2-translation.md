# SMT-LIB2 Translation Rules

[Documentation Hub](../README.md) | [Previous: Z3 SMT Solver Overview](../03-z3-formal-verification/z3-overview.md) | [Next: Overflow and Division-by-Zero Proofs](../03-z3-formal-verification/overflow-and-divzero-proofs.md)

**Section:** 03 Z3 Formal Verification  
**Applies to:** ZNNLM 1.1.0

Exact grammar and operator mapping used by `src/driver/znnlm_drv_z3.c` to translate ZNNLM expressions into valid SMT-LIB2 `(set-logic ALL)` formulas.

## Supported Operators and Constructs

| ZNNLM Construct | SMT-LIB2 Output | Notes |
| :--- | :--- | :--- |
| `a + b`, `a - b`, `a * b` | `(+ a b)`, `(- a b)`, `(* a b)` | Works on both `Int` and `Real` |
| `a / b`, `@divTrunc(a, b)`, `@divFloor(a, b)` | `(div a b)` (Int) or `(/ a b)` (Real) | Auto-checked for `b != 0` |
| `a % b`, `@mod(a, b)`, `@rem(a, b)` | `(mod a b)` | Auto-checked for `b != 0` |
| `a << k`, `a >> k` | `(* a 2^k)`, `(div a 2^k)` | Exact for constant shifts `0..62` |
| `abs(x)`, `@abs(x)` | `(ite (< x 0) (- x) x)` | Exact for `Int` and `Real` |
| `min(a, b)`, `@min(a, b)` | `(ite (<= a b) a b)` | Exact piecewise linear |
| `max(a, b)`, `@max(a, b)` | `(ite (>= a b) a b)` | Exact piecewise linear |
| `if (c) a else b` | `(ite c a b)` | Full conditional expression |
| `and` / `&&`, `or` / `||`, `!` | `(and ...)`, `(or ...)`, `(not ...)` | Exact boolean logic |
| `0x100`, `0b1111`, `0o755` | `256`, `15`, `493` | Parsed directly to exact integers |
| `1e-12`, `3.14159265` | `(/ 1.0 1000000000000.0)`, `(/ 314159265.0 100000000.0)` | Exact rational representation |
| `@intCast(x)`, `@as(T, x)` | `x` | Preserves value with target bit-width bounds |

## Preventing False Positives on Opaque Runtime Calls

Variables initialized from opaque external/runtime functions (whose bodies are not known statically) are **never** declared as unconstrained free variables in Z3. This guarantees zero false-positive counterexamples while still verifying every static expression and native library axiom.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
