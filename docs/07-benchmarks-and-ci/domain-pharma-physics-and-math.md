# Domain Deep Dive: Pharma, Physics, and Math

[Documentation Hub](../README.md) | [Previous: Domain Deep Dive: Cryptography and FinTech](../07-benchmarks-and-ci/domain-cryptography-and-fintech.md) | [Next: CI Pipeline and SHA-256 Manifest Verification](../07-benchmarks-and-ci/ci-and-manifest-verification.md)

**Section:** 07 Benchmarks and CI  
**Applies to:** ZNNLM 1.1.0

Analysis of ZNNLM's performance and numerical stability across pharmaceutical pharmacokinetics, N-body/ODE physics, and extreme-precision mathematics.

## Pharmaceutical Simulation (`PHARMA`)

- Multi-compartment pharmacokinetic dosing simulation sensitive to floating-point drift and step-size instability.
- ZNNLM achieves **#1 on both 1-core (`1548.35 ms`) and 6-core (`484.83 ms`)** ServerBreaker runs with 384-bit `EXACT` parity.

## Physics and Extreme Precision Math (`PHYS`, `MATH`)

- In `MATH`, ZNNLM ranks **#1 in the 7-Domain suite (`22.76 ms`)**.
- On ServerBreaker 6-core `PHYS`, ZNNLM (`2923.68 ms`) scales 2.65x over 1-core and beats C++ (`3681.25 ms`) and C (`3941.59 ms`).
- For ill-conditioned linear systems and catastrophic cancellation, `use math` provides `IntervalF64`, `sumF64NeumaierChecked`, and `solveLinearGaussPivotF64Checked`.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
