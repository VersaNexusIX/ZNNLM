# ZNNLM Architecture

ZNNLM is structured into seven deterministic, fail-closed layers from CLI entry to native ELF output:

1. **CLI & Input Security Gate (`src/znnlm_driver.c`)**: Eliminates shell execution (`fork`/`execvp`/`waitpid` only), validates paths and arguments against injection, traversal, and symlink attacks (`O_NOFOLLOW`), and compiles the driver itself with `PIE`, `NX`, `Full RELRO`, `-fstack-protector-strong`, and `-D_FORTIFY_SOURCE=2`.
2. **Parser & Design-by-Contract Gate**: Validates `.zn` syntax, resolves installed system libraries (`use sys`, `use gpu`, `use math`) via an explicit allowlist, rejects compile-time command execution (`staticExec`), and lowers `requires(...)` / `ensures(...)` into fail-closed assertions.
3. **Parallel Compiler Core**: Compiles `import nim` modules (`--mm:orc` with bounds, overflow, and range checks) concurrently with the Zig Core (`-OReleaseSafe -fPIC -fstrip -mcpu=native`).
4. **Heterogeneous Compute & Adaptive Planner (`lib/std/znnlm_gpu.zig`)**: Combines a Hybrid Spin-Then-Futex `ThreadPool` (0% idle CPU, full online core detection), 4-wide NEON/AVX SIMD, persistent cached `VulkanSession` SPIR-V 1.0 compute pipelines with hardware timestamps, OpenCL/CUDA/ROCm driver probing, and a self-calibrating `ExecutionPlanner`.
5. **Runtime GPU & Memory Guardrails**: Validates SPIR-V magic and size bounds before driver submission, caps buffer allocations at 256 MB, enforces a 10-second GPU fence timeout, and supports differential verification.
6. **Scientific Math & Fast Primitives (`lib/std/znnlm_math.zig`, `lib/std/znnlm_sys.zig`)**: Provides exact `Rational`, `Dual128` autodiff, `f128` linear solvers and numerical integration, `Complex64` FFT/IFFT, hardware ARM64 `crc32cx` / Slicing-by-8 CRC32C, 4-limb Curve25519, overflow-bounded `parseU64Safe`, SIMD `skipSpaces`, and fail-closed RLE.
7. **Hardened Native Linker**: Links compact standalone ELF binaries with `PIE`, `NX`, `Full RELRO`, and 64-byte `PT_TLS` alignment for Linux and Android ARM64.
