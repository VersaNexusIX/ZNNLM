# Installation Guide

[Documentation Hub](../README.md) | [Next: Quick Start Tutorial](../01-getting-started/quick-start.md)

**Section:** 01 Getting Started  
**Applies to:** ZNNLM 1.1.0

<p align="center">
  <img src="../assets/svg/znnlm-architecture-flow.svg" alt="Installation Guide" width="100%">
</p>

This guide explains how to build and install ZNNLM 1.1.0 on Linux, Android ARM64 (Termux), macOS, and BSD systems. It covers automatic dependency resolution, offline builds, and installation path verification.

## Prerequisites

ZNNLM is compiled from a modular C11 driver (`src/driver/`). Only a standard C11 compiler (`gcc` or `clang`) and GNU `make` are strictly required to build the driver itself.

| Component | Role | Required | Auto-Installed by `make` |
| :--- | :--- | :--- | :--- |
| `gcc` or `clang` | Compiles driver, native C11 fallback, and final ELF linking | Yes | Host toolchain |
| `z3` | Compile-time SMT-LIB2 formal contract and library verification | Recommended | Yes (package manager or source) |
| `zig` | High-performance native code generation, SIMD, and stdlib | Recommended | Yes (package manager or in-tree `stage1`) |
| `nim` | Optional Nim FFI bridge for `.nim` module imports | Optional | Yes (package manager or `nim_core`) |

## Standard Installation

Extract the release archive or clone the repository, then run `make install`:

```bash
cd ~/ZNNLM
make install PREFIX=$PREFIX
```

On standard Linux or macOS systems where `$PREFIX` is unset, `PREFIX` defaults to `/usr/local`:

```bash
sudo make install
```

During `make`, the `ensure-toolchain` target checks for `z3`, `zig`, and `nim`. If any tool is absent, `Makefile` attempts a fast installation through the host package manager (`pkg`, `apt-get`, `dnf`, `pacman`, `brew`, or `apk`). If the package manager does not provide the tool, `Makefile` falls back to building from source (`install-z3-source`, `install-zig-source`, `install-nim-source`).

## Installed File Layout

Running `make install` places the following files under `$(PREFIX)`:

| Installed Path | Purpose |
| :--- | :--- |
| `$(PREFIX)/bin/znnlm` | Hardened ZNNLM compiler driver binary |
| `$(PREFIX)/bin/ZNNLM` | Convenience symlink to `znnlm` |
| `$(PREFIX)/lib/znnlm/znnlm_sys.zig` | Native `use sys` standard library |
| `$(PREFIX)/lib/znnlm/znnlm_math.zig` | Native `use math` standard library |
| `$(PREFIX)/lib/znnlm/znnlm_gpu.zig` | Native `use gpu` standard library |
| `$(PREFIX)/lib/znnlm/znnlm_gfx.zig` | Native `use gfx` standard library |
| `$(PREFIX)/lib/znnlm/znnlm_z3.zig` | Native `use z3` standard library |
| `$(PREFIX)/lib/znnlm/include/zig.h` | C backend header for embedded Zig mode |

## Verifying Your Installation

```bash
znnlm version
znnlm doctor
znnlm gpu
```

A healthy installation reports `gcc`, `z3`, and `zig` as `ready` and lists available CPU cores and GPU runtimes.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
