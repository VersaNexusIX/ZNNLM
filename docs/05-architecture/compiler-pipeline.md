# Compiler Pipeline Architecture

<p align="center">
  <img src="../../assets/znnlm-pipeline.jpg" alt="ZNNLM Four-Stage Modular Pipeline" width="100%">
</p>

[Documentation Hub](../README.md) | [Previous: use z3: Native SMT Solver API](../04-standard-library/z3-library.md) | [Next: Modular Driver Design (src/driver/)](../05-architecture/modular-driver-design.md)

**Section:** 05 Architecture  
**Applies to:** ZNNLM 1.1.0

<p align="center">
  <img src="../assets/svg/znnlm-architecture-flow.svg" alt="Compiler Pipeline Architecture" width="100%">
</p>

Deep dive into the 5-stage ZNNLM compilation pipeline from single-read source ingestion to atomic ELF binary publication.

## End-to-End Execution Flow

1. **Environment & Path Gate (`znnlm_drv_env.c`, `znnlm_drv_fs.c`)**: Rejects `LD_PRELOAD`/`LD_LIBRARY_PATH`/`LD_PROFILE`, validates input/output paths against traversal, and reads the source file once into memory to eliminate TOCTOU races.
2. **Static Security Scanner (`znnlm_drv_secscan.c`)**: Scans raw bytes for NUL/C1 control characters and blocks forbidden Zig/Nim primitives before staging.
3. **Z3 SMT Solver (`znnlm_drv_z3.c`)**: Extracts typed bindings, array literals, contracts, and native library calls; generates SMT-LIB2 queries; fails closed on any counterexample.
4. **Concurrent Codegen (`znnlm_drv_compile.c`, `znnlm_drv_nim.c`, `znnlm_drv_codegen_c.c`)**: Compiles Zig core and any Nim FFI bridges concurrently (or uses the native C11 backend when Zig is absent).
5. **Hardened Linking & Atomic Publish**: Injects 64-byte `PT_TLS` alignment, links with `PIE` + `Full RELRO` + `NX`, and atomically renames the binary into place.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
