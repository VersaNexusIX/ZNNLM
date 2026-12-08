# Zero-Zig Native C11 Backend

[Documentation Hub](../README.md) | [Previous: Modular Driver Design (src/driver/)](../05-architecture/modular-driver-design.md) | [Next: Embedded Zig1 Single-Binary Mode](../05-architecture/embedded-zig-single-binary.md)

**Section:** 05 Architecture  
**Applies to:** ZNNLM 1.1.0

Architecture of `src/driver/znnlm_drv_codegen_c.c`, enabling standalone `.zn` programs to compile and run natively in ~55 ms even on systems without Zig or Nim.

## Activation Criteria

When `zig` is not found in `PATH` and the `.zn` file has no external `.nim` or `.zig` imports, `znnlm_drv_compile.c` dispatches automatically to `compile_znnlm_native_c()`.

## Aggressive Optimization + Hardening Flags

Every C11-compiled binary receives both high-speed optimization and memory-safety flags:

- **Speed**: `-std=c11 -O3 -fomit-frame-pointer -funroll-loops -fstrict-aliasing -ffunction-sections -fdata-sections -Wl,--gc-sections`
- **Security**: `-fPIE -pie -fstack-protector-strong -D_FORTIFY_SOURCE=2 -fno-delete-null-pointer-checks -Wl,-z,relro,-z,now -Wl,-z,noexecstack -Wl,--as-needed`

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
