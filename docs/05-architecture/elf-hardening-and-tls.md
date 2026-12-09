# ELF Binary Hardening and 64B PT_TLS

<p align="center">
  <img src="../../assets/znnlm-sandbox-vault.jpg" alt="ZNNLM Hardened ELF and Sandbox Vault" width="100%">
</p>

[Documentation Hub](../README.md) | [Previous: Embedded Zig1 Single-Binary Mode](../05-architecture/embedded-zig-single-binary.md) | [Next: Heterogeneous GPU ExecutionPlanner](../05-architecture/gpu-execution-planner.md)

**Section:** 05 Architecture  
**Applies to:** ZNNLM 1.1.0

<p align="center">
  <img src="../assets/svg/znnlm-security-layers.svg" alt="ELF Binary Hardening and 64B PT_TLS" width="100%">
</p>

Detailed breakdown of every binary exploit mitigation enforced on ZNNLM output executables and how CI verifies them using `readelf`.

## Mandatory ELF Mitigations

| Mitigation | Linker / Compiler Flag | Attack Class Prevented |
| :--- | :--- | :--- |
| Full ASLR (PIE) | `-fPIE -pie` | Return-oriented programming (ROP) with fixed code addresses |
| Full RELRO | `-Wl,-z,relro,-z,now` | GOT overwrite attacks after dynamic linking |
| Non-Executable Stack (NX) | `-Wl,-z,noexecstack` | Stack shellcode execution |
| Stack Canaries | `-fstack-protector-strong` | Stack buffer overflow control-flow hijacking |
| Fortified libc | `-D_FORTIFY_SOURCE=2` | Static/dynamic buffer size checks on `memcpy`/`snprintf` |
| 64-byte `PT_TLS` | `tls_align.S` (`.p2align 6`) | Android Bionic `linker64` startup crashes |

## Verifying Any Output Binary

```bash
znnlm build examples/hello_merge.zn ./hello_bin
readelf -l ./hello_bin | grep GNU_RELRO
readelf -l ./hello_bin | grep GNU_STACK
readelf -d ./hello_bin | grep BIND_NOW
```

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
