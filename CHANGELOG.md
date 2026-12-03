# Changelog

All notable changes to **ZNNLM** are documented in this file.

## [1.0.0] - 2026-12-03

### Added
- Unified `znnlm` / `ZNNLM` native driver (`src/znnlm_driver.c`) with 4-stage animated compilation UI and monochrome + lime-acid ASCII Home menu.
- Automatic dual-ecosystem import translation for `.nim` and `.zig` modules with atomic `NimMain()` initialization.
- Core safety modules `src/znnlm.zig`, `lib/std/znnlm.zig`, and `nim_core/znnlm_nim_bridge.nim` featuring `AbiSlice`, `SafePtr`, `HeapOwner`, `Distinct` taint types, and `LinearBuffer`.
- Local source bootstrapping for Zig Core and Nim Core plus interactive consent-based Z3 installation.
- Android ARM64 Termux Bionic support (`-fPIC`, system linker integration, 64-byte aligned ELF `.tbss` shim, and NX stack note).
- Bundled examples: `hello_merge.zn`, `flight_sim.zn` (ISA 1976 + RK4), and `impossible_znnlm.zn`.
- Full English documentation suite and Apache 2.0 licensing.
