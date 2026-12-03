<p align="center">
  <img src="assets/znnlm-hero.jpg" alt="ZNNLM — Zig and Nim Language Merge" width="100%">
</p>

# ZNNLM — Zig and Nim Language Merge

[![Version](https://img.shields.io/badge/version-1.0.1-111317?style=flat-square&labelColor=C6FF00&color=111317)](VERSION)
[![License](https://img.shields.io/badge/license-Apache%202.0-111317?style=flat-square)](LICENSE)
[![Core](https://img.shields.io/badge/core-Zig%200.16%20%2B%20Nim%202.x-111317?style=flat-square)](docs/ZNNLM-Architecture.md)
[![Platforms](https://img.shields.io/badge/platforms-Linux%20%7C%20Termux%20ARM64-111317?style=flat-square)](docs/GETTING-STARTED.md)

**ZNNLM** unifies the deterministic systems core of **Zig** (`comptime`, explicit allocators, arbitrary bit-width `packed struct` types) with the formal contract discipline (`requires`, `ensures`, `invariant`, `old()`), effect isolation, `distinct` domain types, and deterministic ORC memory of **Nim** inside a single native toolchain.

One `.zn` source file can import `.zig` and `.nim` modules side by side with zero manual FFI glue, compiling directly into a hardened native binary.

## Highlights

- **Single 21 KB Native Driver**: Builds in under a second via `make` and translates a full RK4 flight-physics module in **0.78 ms** on average.
- **Native Dual-Ecosystem Imports**: `import nim "..."` and `import zig "..."` are automatically staged, wrapped with strict runtime checks and atomic `NimMain()` initialization, and linked into a single binary.
- **Proof-Carrying Elision & Active Contracts**: `requires(...)` and `ensures(...)` stay enforced by default; unsafe check-stripping modes (`ReleaseFast`, `-d:danger`) are rejected.
- **Cross-Heap Anti-SIGSEGV Boundary**: `AbiSlice` (`0x5A4E4E4C` canary + `HeapOwner` tag), `SafePtr` (minimum address `>= 4096` + alignment check), and `NimRuntimeGuard` prevent cross-heap frees and uninitialized runtime crashes.
- **Custom Terminal UI**: Running `./ZNNLM` with no arguments opens the monochrome + lime-acid ASCII Home screen and command menu; compilation renders a 4-stage live pulse-bar pipeline.
- **Linux & Termux ARM64 Native**: Compiles position-independent objects (`-OReleaseSafe -fPIC`) and embeds a 64-byte aligned ELF `.tbss` section with an NX stack note for Android Bionic compatibility.

## Quick Start

```bash
git clone https://github.com/VersaNexusIX/ZNNLM.git
cd ZNNLM
make
./ZNNLM
```

Run the bundled examples immediately:

```bash
./znnlm run examples/hello_merge.zn
./znnlm run examples/flight_sim.zn
./znnlm run examples/impossible_znnlm.zn
```

Install globally (`$PREFIX/bin` on Termux or `/usr/local/bin` on Linux):

```bash
make install
```

## Minimal Dual-Ecosystem Example

```zig
import nim "examples/nim_math.nim"
import zig "examples/zig_math.zig"

pub fn main() void {
    const a: i64 = 40;
    const b: i64 = 2;
    requires(a > 0 and b > 0);
    const sum = nim_math.addSafe(a, b);
    const total = zig_math.multiplySafe(sum, 10);
    ensures(total == 420);
    std.debug.print("ZNNLM result = {d}
", .{total});
}
```

## CLI Overview

| Command | Description |
|---|---|
| `znnlm` / `ZNNLM` | Open the ASCII Home screen and command reference |
| `znnlm build <file.zn> [out]` | Compile `.zn` with auto Zig/Nim bridge into a hardened binary |
| `znnlm run <file.zn>` | Compile and execute immediately |
| `znnlm check <file.zn>` | Validate syntax, contracts, imports, and safety policy |
| `znnlm emit <file.zn>` | Emit translated Zig Core source to stdout |
| `znnlm init <file.zn>` | Create a starter `.zn` module |
| `znnlm doctor` | Inspect local toolchain availability |
| `znnlm clean` | Remove `.znnlm-cache` and temporary outputs |
| `znnlm version` | Print `ZNNLM 1.0.1` |

## Benchmark Snapshot

Measured on Linux `6.12.105+` x86_64 (Intel Xeon Platinum 8481C, median of 3 runs, verified identical checksums):

| Workload | C11 Raw (`gcc -O2`) | **ZNNLM 1.0.1 Hardened** | Node.js v18 | Python 3.11 |
|---|---:|---:|---:|---:|
| **ISA 1976 Flight Physics (300k steps)** | 30.04 ms | **30.08 ms (+0.13%)** | 77.43 ms (2.57x) | 212.69 ms (7.07x) |
| **64-bit Bit-Packed + Overflow (50M iters)** | 18.86 ms | **34.91 ms** | ~49,923 ms (~1,430x) | ~16,974 ms (~486x) |

Full methodology and comparison tables are available in [`docs/ZNNLM-Benchmark-Presentation.md`](docs/ZNNLM-Benchmark-Presentation.md).

## Documentation

- [`docs/GETTING-STARTED.md`](docs/GETTING-STARTED.md) — Installation, Termux ARM64 setup, and local source bootstrapping
- [`docs/LANGUAGE-GUIDE.md`](docs/LANGUAGE-GUIDE.md) — `.zn` syntax, contracts, bit-width types, and Zig/Nim imports
- [`docs/ZNNLM-Architecture.md`](docs/ZNNLM-Architecture.md) — 4-stage pipeline, cross-heap safety, and differentiating components
- [`docs/CLI-REFERENCE.md`](docs/CLI-REFERENCE.md) — Complete CLI flags, exit codes, and environment variables
- [`docs/COMPARISON.md`](docs/COMPARISON.md) — Empirical ReleaseSafe benchmarks (ZNNLM 1.0.1 vs Rust 1.99.1 & 6-language matrix)
- [`docs/ZNNLM-Benchmark-Presentation.md`](docs/ZNNLM-Benchmark-Presentation.md) — Benchmarks and ecosystem comparison
- [`CONTRIBUTING.md`](CONTRIBUTING.md) — Contribution workflow and coding standards
- [`SECURITY.md`](SECURITY.md) — Vulnerability disclosure policy
- [`CHANGELOG.md`](CHANGELOG.md) — Release history

## License

Licensed under the **Apache License, Version 2.0**. See [`LICENSE`](LICENSE) and [`NOTICE`](NOTICE) for full terms and upstream attributions.
