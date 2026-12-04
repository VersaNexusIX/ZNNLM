# Changelog

All notable changes to **ZNNLM** are documented in this file.

## [1.1.0] - 2026-12-05

### Added
- **Installed Native System Libraries (`use sys`, `use gpu`, `use math`)**: `make install` installs core standard libraries to `$(PREFIX)/lib/znnlm/` with allowlisted, `O_NOFOLLOW` fail-closed resolution from any directory.
- **Heterogeneous Compute Runtime (`znnlm_gpu.zig`)**:
  - Hybrid Spin-Then-Futex `ThreadPool` (`std.os.linux.SYS.futex`, 0% idle CPU, full online core detection across Linux glibc and Android Bionic).
  - Explicit 4-wide NEON/AVX SIMD kernels (`@Vector(4, u32)`, `@Vector(4, f32)`).
  - Persistent cached `VulkanSession` compute pipeline (SPIR-V 1.0 shader modules, mapped storage buffers, descriptor sets, hardware `VK_QUERY_TYPE_TIMESTAMP`, and 10-second finite fence timeout) via `dlopen` without SDK headers.
  - Multi-GPU runtime probing (Vulkan, OpenCL, CUDA, ROCm HIP) and `znnlm gpu` CLI command.
  - Self-calibrating `ExecutionPlanner` (`select()` + `observe()`) choosing `CPU_SINGLE`, `CPU_SIMD_PARALLEL`, or `GPU_VULKAN`.
- **Scientific Math & High-Speed Primitives (`znnlm_math.zig`, `znnlm_sys.zig`)**:
  - Exact `Rational` (`i128/i128`), `Dual128` forward-mode automatic differentiation, `newtonRootF128`, `simpsonIntegrateF128`, quad-precision `solveLinearF128`, and `Complex64` Radix-2 FFT/IFFT.
  - Hardware ARM64 `crc32cx`/`crc32cb` with Slicing-by-8 fallback, register-unrolled 4-limb Curve25519, overflow-bounded `parseU64Safe`, SIMD `skipSpaces`, and fail-closed `rleCompressSafe`/`rleDecompressSafe`.
- **Parallel Compilation & Hardening**:
  - Concurrent Stage 2 Nim Auto-Bridge and Stage 3 Zig Core compilation in `src/znnlm_driver.c`.
  - Fail-closed SPIR-V magic/size validation, `<= 256 MB` GPU buffer cap, and hardened C11 driver flags (`PIE`, `NX`, `Full RELRO`, `-fstack-protector-strong`, `-D_FORTIFY_SOURCE=2`).
  - Streamlined CLI home screen focused on essential commands.

## [1.0.1] - 2026-12-03

### Added
- Native Android ARM64 (Termux) Bionic `PT_TLS` 64-byte alignment pinning and `-OReleaseSafe` parity builds.
- Complete English repository documentation and Apache License 2.0 notices.

## [1.0.0] - 2026-12-03

### Added
- Initial ZNNLM release merging Zig Core and Nim Safe Auto-Bridge with `requires`/`ensures` contracts and hardened C11 driver.
