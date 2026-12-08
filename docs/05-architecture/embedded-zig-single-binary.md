# Embedded Zig1 Single-Binary Mode

[Documentation Hub](../README.md) | [Previous: Zero-Zig Native C11 Backend](../05-architecture/c11-fallback-backend.md) | [Next: ELF Binary Hardening and 64B PT_TLS](../05-architecture/elf-hardening-and-tls.md)

**Section:** 05 Architecture  
**Applies to:** ZNNLM 1.1.0

How `make unified` (`EMBED_ZIG=1`) compiles the in-tree `stage1/zig1.wasm` compiler directly into a single ~6.4 MB `./znnlm` executable.

## BusyBox-Style Multicall Architecture

1. `stage1/wasm2c.c` converts `stage1/zig1.wasm` (3.18 MB) into `zig1.c`.
2. `stage1/wasi.c` is compiled with `-Dmain=znnlm_embedded_zig_main`.
3. Both object files link directly into `./znnlm` (`-DZNNLM_EMBEDDED_ZIG=1`).
4. When `./znnlm` invokes itself via `/proc/self/exe --internal-zig build-obj -ofmt=c ...`, `main()` verifies `reject_unsafe_loader_env()` first, then calls `znnlm_embedded_zig_main()` in-process.
5. The generated C99 output plus weak `compiler_rt` float/int conversion helpers link via `gcc` into a hardened native PIE executable.

## Trade-Off

`make unified` requires a one-time compile of `zig1.c` (~43 s at `-O0`, ~94 s at `-O1`), whereas default `make` (`EMBED_ZIG=0`) finishes in ~1.7 seconds and uses prebuilt `zig`.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
