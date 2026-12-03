# ZNNLM 1.0.0 Architecture

<p align="center">
  <img src="../assets/znnlm-pipeline.jpg" alt="ZNNLM 4-Stage Compiler Pipeline" width="100%">
</p>

## 1. Design Philosophy

ZNNLM eliminates the traditional split between low-level machine control and formal contract enforcement. A single `.zn` file can import `.zig` and `.nim` modules side by side with zero manual FFI glue, compiling directly into a native binary with active safety invariants.

## 2. Four-Stage Compilation Pipeline

1. **Stage 1 — Parse & Contract Gate**: Validates paths, enforces security policy, translates `requires`/`ensures`, extracts exported Nim signatures, and stages Zig imports into `.znnlm-cache/`.
2. **Stage 2 — Nim Safe Auto-Bridge**: Wraps imported `.nim` modules with strict check pragmas (`checks: on`, `boundChecks: on`, `overflowChecks: on`, `rangeChecks: on`, `stackTrace: on`) and builds position-independent ORC static libraries (`--app:staticlib --noMain --mm:orc --passC:-fPIC`).
3. **Stage 3 — Zig Core Object**: Compiles the unified entry with `zig build-obj -OReleaseSafe -fPIC`, exporting a clean C entry point while preserving runtime safety checks.
4. **Stage 4 — Native Linker (ELF PT_TLS 64B)**: Links the Zig object, Nim static libraries, and a 64-byte aligned ELF `.tbss` + NX `.note.GNU-stack` assembly shim through the system C linker for seamless Linux and Android ARM64 Bionic execution.

## 3. Six Differentiating Components

1. **Proof-Carrying Elision (PCE)**: Runtime bounds and arithmetic safety checks remain active by default; optimization modes that strip safety checks are rejected unless formal proof obligations hold.
2. **Dual-Ecosystem Auto-Bridge**: Automatic `.nim` and `.zig` staging, compilation, atomic `NimMain()` initialization, and linking without handwritten C headers.
3. **Cross-Heap Memory Guards**: `AbiSlice` (`0x5A4E4E4C` canary + `HeapOwner` tag) paired with `SafePtr` minimum-address (`>= 4096`) and alignment verification.
4. **Arbitrary Bit-Width Types & `comptime`**: Exact-width integers (`u7`, `u19`, `u13`, `u25`) inside `packed struct(u64)` with compile-time layout verification and zero-heap tables.
5. **Taint `distinct` Types & Explicit Effects**: Separates `UntrustedBytes` from `SafeSql` and `VerifiedUrl` at the type level while isolating `pure` functions from I/O and allocation effects.
6. **Native Linux & Termux ARM64 Execution**: Eliminates Android NDK CRT lookups, PIE relocation errors, and Bionic `PT_TLS` underalignment by design.
