# Production Readiness Checklist

[Documentation Hub](../README.md) | [Previous: Language Comparison Matrix](../08-evaluation/language-comparison-matrix.md) | [Next: Recipe: Building Fail-Closed Scientific Solvers](../09-guides-and-recipes/building-scientific-solvers.md)

**Section:** 08 Honest Evaluation  
**Applies to:** ZNNLM 1.1.0

Practical engineering checklist for teams evaluating or deploying ZNNLM 1.1.0 in scientific, financial, or edge compute pipelines.

## Adoption Checklist

- [ ] Run `znnlm doctor` and confirm `gcc`, `z3`, and `zig` report `ready`.
- [ ] Verify manifest integrity (`ZNNLM_MERGE_MANIFEST.json`) in your CI pipeline.
- [ ] Run `znnlm verify <file.zn>` as a mandatory pre-merge gate on all `.zn` modules.
- [ ] Audit output binaries with `readelf -l` and `readelf -d` for `GNU_RELRO`, `GNU_STACK` (`RW`), and `BIND_NOW`.
- [ ] Benchmark your specific target workload on target hardware (especially when choosing between `CPU_SIMD_PARALLEL` and `GPU_VULKAN`).
- [ ] Pin `AUTO_DEPS=0` in air-gapped CI runners.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
