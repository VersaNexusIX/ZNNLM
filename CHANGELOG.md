# Changelog

All notable changes to **ZNNLM** are documented in this file.

## [1.0.1] - 2026-12-03

### Improved
- Enabled `-fstrip`, `-mcpu=native`, persistent `--global-cache-dir` (`$HOME/.cache/znnlm`), and local `--cache-dir` in Zig Core object compilation for significantly smaller binaries, faster warm rebuilds, and native CPU instruction tuning while preserving `-OReleaseSafe`.
- Added `-d:release --passC:-O3` alongside strict `--checks:on --boundChecks:on --overflowChecks:on --rangeChecks:on` in the Nim Safe Auto-Bridge.
- Hardened native linking with `-O3 -s -Wl,--gc-sections -fstack-protector-strong -Wl,-z,relro,-z,now` (Full RELRO + stripped dead sections + NX stack).

## [1.0.0] - 2026-12-03

### Added
- Unified `znnlm` / `ZNNLM` native driver (`src/znnlm_driver.c`) with 4-stage animated compilation UI and monochrome + lime-acid ASCII Home menu.
- Automatic dual-ecosystem import translation for `.nim` and `.zig` modules with atomic `NimMain()` initialization.
- Core safety modules `src/znnlm.zig`, `lib/std/znnlm.zig`, and `nim_core/znnlm_nim_bridge.nim` featuring `AbiSlice`, `SafePtr`, `HeapOwner`, `Distinct` taint types, and `LinearBuffer`.
- Local source bootstrapping for Zig Core and Nim Core plus interactive consent-based Z3 installation.
- Android ARM64 Termux Bionic support (`-fPIC`, system linker integration, 64-byte aligned ELF `.tbss` shim, and NX stack note).
- Bundled examples: `hello_merge.zn`, `flight_sim.zn` (ISA 1976 + RK4), and `impossible_znnlm.zn`.
- Full English documentation suite and Apache 2.0 licensing.
