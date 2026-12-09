# Security Threat Model

<p align="center">
  <img src="../../assets/znnlm-sandbox-vault.jpg" alt="ZNNLM Concentric Security Architecture" width="100%">
</p>

[Documentation Hub](../README.md) | [Previous: Heterogeneous GPU ExecutionPlanner](../05-architecture/gpu-execution-planner.md) | [Next: Static Security Scanner Rules](../06-security-and-red-teaming/security-scanner-rules.md)

**Section:** 06 Security and Red Teaming  
**Applies to:** ZNNLM 1.1.0

<p align="center">
  <img src="../assets/svg/znnlm-security-layers.svg" alt="Security Threat Model" width="100%">
</p>

Formal Purple Team threat model defining trust boundaries, attacker capabilities, assets protected, and fail-closed invariants across the ZNNLM compiler and runtime.

## Trust Boundaries

1. **Untrusted Source Input**: `.zn`, `.zig`, and `.nim` files may contain malicious payloads attempting command injection at compile time, memory corruption at runtime, or symlink races during staging.
2. **Host Environment**: Caller environment variables (`LD_PRELOAD`, `LD_LIBRARY_PATH`, `LD_PROFILE`, `PATH`) are treated as potentially hostile.
3. **Subprocess Boundary**: Compiler tools (`z3`, `zig`, `nim`, `gcc`) are executed via `fork` + `execv` with explicit argument vectors and strict timeouts, never via `/bin/sh` or `system()`.

## Assets Protected

- Host filesystem integrity (preventing arbitrary file read/write via compiler macros or `staticExec`).
- Compiler host process memory and dynamic loader state.
- Output binary integrity (atomic rename, `PIE`/`RELRO`/`NX`).
- Mathematical correctness of declared safety invariants (Z3 SMT gate).

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
