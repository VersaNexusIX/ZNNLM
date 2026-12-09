# ZNNLM

<p align="center">
  <img src="assets/znnlm-hero.jpg" alt="ZNNLM Architectural Monolith" width="100%">
</p>

<p align="center">
  <strong>Zig and Nim Language Merge</strong><br>
  Native Zig Execution | Nim FFI Bridge | Z3 SMT Formal Verification | Installed System Libraries | Hardened ELF Output
</p>

<p align="center">
  <a href="VERSION"><img src="https://img.shields.io/badge/version-1.1.0-111317?style=flat-square&labelColor=C6FF00&color=111317" alt="Version 1.1.0"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache%202.0-111317?style=flat-square" alt="Apache 2.0"></a>
  <a href="docs/ZNNLM-Architecture.md"><img src="https://img.shields.io/badge/core-Zig%20%2B%20Nim%20%2B%20Z3-111317?style=flat-square" alt="Core"></a>
  <a href="docs/GETTING-STARTED.md"><img src="https://img.shields.io/badge/platforms-Linux%20%7C%20Android%20%7C%20macOS%20%7C%20BSD-111317?style=flat-square" alt="Platforms"></a>
</p>

**ZNNLM** combines deterministic low-level execution from **Zig** with **Nim** interoperability and compile-time **Z3 SMT Solver** verification inside a single hardened C11 driver.

Running `make install` installs the `znnlm` binary and five native system libraries (`sys`, `math`, `gpu`, `gfx`, `z3`) into `$(PREFIX)/lib/znnlm/`, enabling `.zn` programs anywhere on the system to use formal contract proofs, compensated precision math, 2D/3D software rendering, SIMD/Futex thread pools, and Vulkan GPU compute.

## Static Soundness and Features

<p align="center">
  <img src="assets/znnlm-z3-soundness.jpg" alt="ZNNLM Z3 Formal Verification Lattice" width="100%">
</p>

- **Compile-Time Z3 SMT Solver**: Proves `requires`, `invariant`, and `ensures` contracts via SMT-LIB2 (`ALL`) with SSA variable versioning for reassignments, IEEE-754 `(_ FloatingPoint 11 53)` semantics for `f64`, exact `@divTrunc`/`@divFloor`/`@rem` integer division models, exact integer bit-width bounds (`i8`..`i64`, `u8`..`u64`), and fail-closed rejection of unverifiable contracts under `znnlm verify`.
- **Five Installed System Libraries**:
  - `use sys`: Monotonic clock, safe allocation limits, hardware CRC32C, and safe parsing/compression primitives.
  - `use math`: `Rational`, `Dual128`, `IntervalF64`, compensated Neumaier summation, fail-closed linear solvers, FFT, and Curve25519.
  - `use gpu`: Hybrid Spin-Then-Futex `ThreadPool`, 4-wide SIMD, cached Vulkan compute pipeline, multi-GPU probing, and EWMA `ExecutionPlanner`.
  - `use gfx`: Bounded 2D/3D canvas, Z-buffer triangles, 3D raytraced spheres, and 24-bit ANSI TrueColor half-block output.
  - `use z3`: Native runtime SMT-LIB2 solver bindings (`z3.checkSmt2`, `z3.prove`).
- **Unified Grammar**: Multi-module `use math, gfx, sys`, aliases (`use math as m`), `import "file.nim" as nm`, `invariant(...)`, `fn main() void` / `!void`, and implicit `print`. See [docs/ZNNLM_GRAMMAR.md](docs/ZNNLM_GRAMMAR.md).
- **Flexible Backends**: Uses Zig and Nim when installed, falls back cleanly to a built-in native C11 backend when Zig is absent, and supports optional single-binary compilation (`make unified`).

## Quick Start

```bash
make
make install PREFIX=$PREFIX
znnlm doctor
znnlm verify examples/z3_strict_suite.zn
znnlm run examples/render_and_extreme_math.zn
```

Toolchain auto-installation is opt-in (`AUTO_DEPS ?= 0`). To install missing `z3`, `zig`, or `nim` dependencies automatically:

```bash
make install-deps
```

## Example Program

```zig
use math, sys

fn main() !void {
    const balance: i64 = 10000;
    const transfer: i64 = 2500;
    requires(balance >= 0 and transfer > 0 and transfer <= balance);

    const remaining: i64 = balance - transfer;
    invariant(remaining >= 0);
    ensures(remaining + transfer == balance);

    const r = try math.Rational.initChecked(1, 3);
    print("remaining={d}, ratio={d}/{d}
", .{ remaining, r.num, r.den });
}
```

## Architecture

<p align="center">
  <img src="assets/znnlm-pipeline.jpg" alt="ZNNLM Four-Stage Modular Pipeline" width="100%">
</p>

<p align="center">
  <img src="docs/assets/svg/znnlm-architecture-flow.svg" alt="ZNNLM Compilation and Verification Flow" width="100%">
</p>

1. **Parser and Security Scanner**: Rejects binary/NUL inputs, unsafe imports, and path traversal before staging.
2. **Z3 SMT Solver**: Translates bindings, SSA mutations, IEEE-754 expressions, and contracts to SMT-LIB2 and rejects counterexamples fail-closed.
3. **Zig / Nim / C11 Compilation**: Compiles `.zn` and optional `.nim` FFI modules concurrently.
4. **Native Linker**: Produces `PIE`, `NX`, `Full RELRO`, and `BIND_NOW` binaries with 64-byte `PT_TLS` alignment for Linux and Android Bionic.

## Execution Sandboxing and Binary Hardening

<p align="center">
  <img src="assets/znnlm-sandbox-vault.jpg" alt="ZNNLM Concentric Sandbox and Hardened Runtime Vault" width="100%">
</p>

The modular driver (`src/driver/`) eliminates shell invocation (`fork`/`execv`/`waitpid` only), enforces `O_NOFOLLOW` staging, and runs compiled programs inside OS-specific sandboxes (Linux Landlock LSM and rlimits, Android Bionic, BSD, Win32). ELF security headers (`GNU_RELRO`, `BIND_NOW`, and non-executable `GNU_STACK`) are verified continuously in CI.

## Verified Benchmarks

<p align="center">
  <img src="assets/znnlm-bench-telemetry.jpg" alt="ZNNLM Benchmark Performance Monoliths" width="100%">
</p>

<p align="center">
  <img src="docs/assets/svg/znnlm-bench-7domain.svg" alt="ZNNLM 7-Domain Offline Benchmark" width="100%">
</p>

<p align="center">
  <img src="docs/assets/svg/znnlm-bench-serverbreaker.svg" alt="ZNNLM ServerBreaker 6-Core Extreme Benchmark" width="100%">
</p>

## Documentation

- [Complete Documentation Portal (70+ Guides & Vector Diagrams)](docs/README.md)
- [Getting Started](docs/GETTING-STARTED.md)
- [Grammar Specification](docs/ZNNLM_GRAMMAR.md)
- [CLI Reference](docs/CLI-REFERENCE.md)
- [Architecture](docs/ZNNLM-Architecture.md)
- [Language Guide](docs/LANGUAGE-GUIDE.md)
- [Examples Catalog](examples/README.md)
- [Security Policy](SECURITY.md)
- [Contributing](CONTRIBUTING.md)

## License

Apache License 2.0. See [LICENSE](LICENSE) and [NOTICE](NOTICE).
