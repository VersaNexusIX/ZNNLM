# Architecture Roadmap (1.1.0 to 2.0)

[Documentation Hub](../README.md) | [Previous: Reproducing Benchmarks Offline](../07-benchmarks-and-ci/reproducing-benchmarks-offline.md) | [Next: Frequently Asked Questions (FAQ)](../09-guides-and-recipes/faq.md)

**Section:** 08 Honest Evaluation  
**Applies to:** ZNNLM 1.1.0

Transparent engineering roadmap outlining planned improvements in SMT coverage, cross-platform builds, and native library expansion.

## Planned Milestones

- **1.2.x**: Loop invariant induction templates in Z3, multi-function interprocedural contract propagation, and parallel `zig1.c` chunked compilation for faster `make unified` builds.
- **1.3.x**: Native `use net` (TLS-only allowlisted HTTP client) and `use crypto` (audited SHA-256, ChaCha20-Poly1305, Ed25519).
- **2.0.0**: Self-hosted ZNNLM frontend with native incremental proof caching.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
