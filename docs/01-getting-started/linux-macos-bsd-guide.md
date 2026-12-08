# Linux, macOS, and BSD Guide

[Documentation Hub](../README.md) | [Previous: Android ARM64 (Termux) Guide](../01-getting-started/android-termux-guide.md) | [Next: Offline Builds and Single-Binary Mode](../01-getting-started/offline-and-single-binary.md)

**Section:** 01 Getting Started  
**Applies to:** ZNNLM 1.1.0

<p align="center">
  <img src="../assets/svg/znnlm-driver-modules.svg" alt="Linux, macOS, and BSD Guide" width="100%">
</p>

Platform-specific build flags, security sandboxes, and linker hardening behavior across Linux glibc/musl, macOS Darwin, and FreeBSD/OpenBSD/NetBSD.

## Automatic Target Detection

The ZNNLM `Makefile` detects both `TARGET_OS` and `TARGET_ARCH` automatically. Inspect your detected configuration at any time:

```bash
make arch
```

| Target OS | Sandbox Module | Hardening Flags |
| :--- | :--- | :--- |
| `linux` | `znnlm_drv_sandbox_linux.c` | PIE, Full RELRO, NX, stack-protector-strong, stack-clash, CET/BTI, Landlock LSM |
| `android` | `znnlm_drv_sandbox_android.c` | PIE, Full RELRO, NX, stack-protector-strong, 64B `PT_TLS`, Bionic rlimits |
| `darwin` | `znnlm_drv_sandbox_bsd.c` | PIE, `-Wl,-bind_at_load`, stack-protector-strong, POSIX rlimits |
| `bsd` | `znnlm_drv_sandbox_bsd.c` | PIE, Full RELRO, NX, stack-protector-strong, POSIX rlimits |
| `windows` | `znnlm_drv_win32.c` | Win32 process isolation, Kernel32/Advapi32 APIs |

## Linux Landlock LSM

On Linux kernels 5.13+ with Landlock enabled, `znnlm run` restricts child process filesystem access before execution. In container environments where Landlock is disabled by the host kernel, pass `--allow-no-landlock` explicitly:

```bash
znnlm run examples/z3_formal_proof.zn --allow-no-landlock
```

ZNNLM never silently disables Landlock; degraded mode requires explicit opt-in.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
