# Changelog

All notable changes to **ZNNLM** are documented in this file.

## [1.1.0] - 2026-12-08

### Added
- **Modular Driver Architecture (`src/driver/`)**: Split the C11 driver into 13 focused modules (environment, filesystem, process, GPU probing, security scanner, Nim bridge, Z3 SMT verifier, C11 backend, compiler pipeline, CLI, and per-OS sandboxes for Linux, Android, BSD, and Win32) with `src/znnlm_driver.c` as a compatibility facade.
- **Z3 SMT Solver Integration (`src/driver/znnlm_drv_z3.c`, `lib/std/znnlm_z3.zig`)**:
  - Compile-time SMT-LIB2 verification (`(set-logic ALL)`) for `requires`, `invariant`, and `ensures` contracts.
  - Exact bit-width overflow checks (`i8`..`i64`, `u8`..`u64`), division/modulo-by-zero checks, real and scientific notation arithmetic (`f32`, `f64`), hex/binary/octal literals, `abs`/`min`/`max`, shifts, and ternary expressions.
  - Native library axioms for `math`, `gfx`, and `sys` (including exact rational sum verification for `math.sumF64NeumaierChecked`, non-zero divisor proofs for `IntervalF64.divChecked` and `Rational.init`, and canvas bounds proofs for `gfx.Canvas.init`).
  - New `znnlm verify <file.zn>` command and native runtime library `use z3`.
- **Native System Libraries (`use sys`, `use math`, `use gpu`, `use gfx`, `use z3`)**:
  - Added `use gfx` (`lib/std/znnlm_gfx.zig`) with bounded 2D/3D software rendering, Z-buffer triangles, 3D raytraced spheres, and 24-bit ANSI half-block output.
  - Added fail-closed extreme precision math in `lib/std/znnlm_math.zig` (`IntervalF64`, `sumF64NeumaierChecked`, `dotF64CompensatedChecked`, `gemmF64SimdChecked`, `solveLinearGaussPivotF64Checked`).
  - Upgraded `ExecutionPlanner` in `lib/std/znnlm_gpu.zig` with per-kernel EWMA calibration and memory budget gating.
- **Unified Grammar (`docs/ZNNLM_GRAMMAR.md`)**: Supports multi-module `use math, gpu, sys, gfx, z3`, aliases (`use math as m`), `import "file.nim" as nm`, `invariant(...)`, concise `fn main() void` / `!void`, and implicit `print`.
- **Zero-Zig C11 Fallback and Optional Single-Binary Mode**: Added `src/driver/znnlm_drv_codegen_c.c` for builds without Zig, plus optional `make unified` (`EMBED_ZIG=1`) and automatic toolchain setup during `make`.

## [1.0.1] - 2026-12-03

### Added
- Native Android ARM64 (Termux) Bionic `PT_TLS` 64-byte alignment pinning and `-OReleaseSafe` parity builds.
- Complete English repository documentation and Apache License 2.0 notices.

## [1.0.0] - 2026-12-03

### Added
- Initial ZNNLM release merging Zig Core and Nim Safe Auto-Bridge with `requires`/`ensures` contracts and hardened C11 driver.
