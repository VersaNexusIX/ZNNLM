# Standard Library Overview

[Documentation Hub](../README.md) | [Previous: Runtime Z3 via `use z3`](../03-z3-formal-verification/runtime-z3-library.md) | [Next: use sys: System Primitives](../04-standard-library/sys-library.md)

**Section:** 04 Standard Library  
**Applies to:** ZNNLM 1.1.0

Overview of ZNNLM's five installed native system libraries (`sys`, `math`, `gpu`, `gfx`, `z3`), their allowlisted resolution mechanism, and zero-dependency offline guarantees.

## The Five Native Libraries

All five standard libraries are installed to `$(PREFIX)/lib/znnlm/` by `make install` and imported via `use <name>`:

| Module | Source File | Core Capabilities |
| :--- | :--- | :--- |
| `use sys` | `lib/std/znnlm_sys.zig` | Monotonic clock, safe allocation caps, hardware CRC32C, overflow-safe parsing, RLE |
| `use math` | `lib/std/znnlm_math.zig` | `Rational`, `Dual128`, `IntervalF64`, Neumaier sum, `f128` linear solver, FFT, Curve25519 |
| `use gpu` | `lib/std/znnlm_gpu.zig` | Futex `ThreadPool`, 4-wide SIMD, cached Vulkan SPIR-V session, EWMA `ExecutionPlanner` |
| `use gfx` | `lib/std/znnlm_gfx.zig` | Bounded 2D/3D `Canvas`, Bresenham lines, Z-buffer triangles, 3D Phong raytraced spheres |
| `use z3` | `lib/std/znnlm_z3.zig` | Native runtime SMT-LIB2 verification (`checkSmt2`, `prove`) |

## Secure Resolution

`znnlm_drv_fs.c` resolves `use` directives strictly against a hardcoded allowlist (`sys`, `math`, `gpu`, `gfx`, `z3`) using `O_NOFOLLOW` file descriptors. Arbitrary module paths or symlink swaps are rejected fail-closed.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
