# Language Comparison Matrix

[Documentation Hub](../README.md) | [Previous: Limitations and Trade-Offs (Honest Assessment)](../08-evaluation/limitations-and-tradeoffs.md) | [Next: Production Readiness Checklist](../08-evaluation/production-readiness-checklist.md)

**Section:** 08 Honest Evaluation  
**Applies to:** ZNNLM 1.1.0

<p align="center">
  <img src="../assets/svg/znnlm-bench-7domain.svg" alt="Language Comparison Matrix" width="100%">
</p>

Side-by-side technical comparison of ZNNLM 1.1.0 against Rust, Zig, Nim, C, C++, and Go across safety, formal verification, performance, and mobile support.

## Technical Feature Matrix

| Capability | ZNNLM 1.1.0 | Rust | Zig | Nim | C / C++ | Go |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| Compile-Time Z3 SMT Proofs | Built-in | External crates | No | Experimental (DrNim) | External tools | No |
| Memory Safety Model | ReleaseSafe + Secscan + Contracts | Borrow checker | Optional ReleaseSafe | ORC / ARC | Manual | Tracing GC |
| Zero GC Pauses | Yes | Yes | Yes | Deterministic ORC | Yes | No (GC) |
| Built-In Vulkan Compute | Yes (`use gpu`) | External crate | External pkg | External pkg | External SDK | External pkg |
| Built-In Interval & Neumaier Math | Yes (`use math`) | External crate | Manual | Manual | Manual | Manual |
| Android Termux 64B `PT_TLS` | Automatic | Manual / NDK | Partial | Manual | Manual | Yes |
| Hardened ELF (`PIE`+`RELRO`+`NX`) | Default | Platform-dependent | Platform-dependent | Platform-dependent | Manual flags | Partial |
| 6-Core ServerBreaker Total | **4621.69 ms** | 4594.00 ms | N/A | N/A | 5951.58 / 5669.70 ms | N/A |
| 7-Domain Offline Total | **301.03 ms** | 299.14 ms | 313.60 ms | 304.99 ms | 315.65 / 317.63 ms | 298.20 ms |

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
