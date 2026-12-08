# Offline Builds and Single-Binary Mode

[Documentation Hub](../README.md) | [Previous: Linux, macOS, and BSD Guide](../01-getting-started/linux-macos-bsd-guide.md) | [Next: Troubleshooting Guide](../01-getting-started/troubleshooting.md)

**Section:** 01 Getting Started  
**Applies to:** ZNNLM 1.1.0

<p align="center">
  <img src="../assets/svg/znnlm-architecture-flow.svg" alt="Offline Builds and Single-Binary Mode" width="100%">
</p>

How to build and run ZNNLM in air-gapped or offline environments without internet access, using either the Zero-Zig C11 fallback backend or the optional single-binary embedded Zig1 build.

## Offline Build Mode (`AUTO_DEPS=0`)

To compile ZNNLM without touching any network or package manager:

```bash
make AUTO_DEPS=0
```

This builds `./znnlm` in under 2 seconds using only the local C11 compiler (`gcc` or `clang`).

## Built-In Native C11 Fallback

When `zig` is not installed on the host machine, ZNNLM automatically switches to `src/driver/znnlm_drv_codegen_c.c` for self-contained `.zn` programs:

- Translates `.zn` bindings, arithmetic, contracts, and `print` statements directly into C11.
- Compiles via `gcc`/`clang` with `-O3 -fomit-frame-pointer -funroll-loops -fPIE -pie -fstack-protector-strong -Wl,-z,relro,-z,now -Wl,-z,noexecstack`.
- Executes in ~55 ms total compile-plus-run time on x86_64 Linux.

## Single-Binary Embedded Zig1 Mode (`make unified`)

The ZNNLM repository bundles Zig's `stage1/zig1.wasm`, `wasm2c.c`, and `wasi.c`. Running:

```bash
make unified AUTO_DEPS=0
```

compiles `stage1/zig1.wasm` into `zig1.o` + `wasi.o` and links it directly into a single ~6.4 MB `./znnlm` executable (`-DZNNLM_EMBEDDED_ZIG=1`). When invoked, `./znnlm` dispatches `--internal-zig` in-process (after passing `reject_unsafe_loader_env()`), compiling full `use math`, `use gfx`, `use gpu`, and `use sys` programs with zero external Zig installation.

Use `make lite` (default, `EMBED_ZIG=0`) for fast 2-second driver builds when external `zig` is installed.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
