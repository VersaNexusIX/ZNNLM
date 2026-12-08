# CI Pipeline and SHA-256 Manifest Verification

[Documentation Hub](../README.md) | [Previous: Domain Deep Dive: Pharma, Physics, and Math](../07-benchmarks-and-ci/domain-pharma-physics-and-math.md) | [Next: Strengths and Advantages of ZNNLM](../08-evaluation/strengths-and-advantages.md)

**Section:** 07 Benchmarks and CI  
**Applies to:** ZNNLM 1.1.0

<p align="center">
  <img src="../assets/svg/znnlm-ci-pipeline.svg" alt="CI Pipeline and SHA-256 Manifest Verification" width="100%">
</p>

Documentation of `.github/workflows/ci.yml` and `ZNNLM_MERGE_MANIFEST.json`, detailing every automated integrity, security, and binary hardening gate.

## Five Automated CI Gates

1. **Manifest Integrity**: Verifies all 60+ SHA-256 digests in `ZNNLM_MERGE_MANIFEST.json` and confirms zero raw NUL bytes in source files.
2. **Driver Build & Examples**: Compiles `./znnlm` with strict `-Werror` and runs `znnlm check` across all 10 examples.
3. **Negative Red Team Suite**: Runs 91 malicious Zig, Nim, and environment injection payloads, failing CI if even a single payload passes.
4. **Native Stdlib Unit Tests**: Executes `zig test` on `znnlm.zig`, `znnlm_math.zig`, `znnlm_sys.zig`, `znnlm_gpu.zig`, `znnlm_gfx.zig`, `znnlm_z3.zig`, and `nim check` on `znnlm_nim_bridge.nim`.
5. **ELF Hardening Audit**: Builds `examples/hello_merge.zn` and asserts `GNU_RELRO`, `GNU_STACK` (`RW`), and `BIND_NOW` via `readelf`.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
