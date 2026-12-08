# Android ARM64 (Termux) Guide

[Documentation Hub](../README.md) | [Previous: Quick Start Tutorial](../01-getting-started/quick-start.md) | [Next: Linux, macOS, and BSD Guide](../01-getting-started/linux-macos-bsd-guide.md)

**Section:** 01 Getting Started  
**Applies to:** ZNNLM 1.1.0

<p align="center">
  <img src="../assets/svg/znnlm-gpu-scheduler-flow.svg" alt="Android ARM64 (Termux) Guide" width="100%">
</p>

ZNNLM 1.1.0 is engineered as a first-class toolchain for Android ARM64 devices running Termux and Bionic libc, including 64-byte PT_TLS alignment pinning and SELinux-safe Vulkan GPU probing.

## Why Android Requires Special Handling

Standard Linux binaries frequently crash on Android Bionic due to two platform constraints:

1. **64-byte `PT_TLS` Alignment**: Android Bionic's dynamic linker (`linker64`) enforces strict 64-byte alignment on Thread-Local Storage segments. ZNNLM automatically injects an assembly alignment section (`tls_align.S`) during linking so every output ELF satisfies Bionic's loader.
2. **SELinux and `dlopen` Restrictions**: On non-rooted Android devices, opening `/` with `O_DIRECTORY` fails with `EACCES`, and Bionic rejects `dlopen("/proc/self/fd/...")`. ZNNLM's `znnlm_drv_gpu.c` and `znnlm_drv_sandbox_android.c` handle both constraints natively without requiring root access.

## One-Command Termux Setup

```bash
pkg update && pkg install -y clang make git z3 zig nim
cd ~/ZNNLM
make install PREFIX=$PREFIX
```

## Verified Snapdragon 665 Results

On a 6-core/8-core ARM64 Android Termux device (Snapdragon 665, Adreno 610):

- `znnlm gpu` detects `Vulkan driver detected` (`Vulkan=true`), delivering `9.71x` speedup (`4.46 GFLOP/s`) on GPU compute workloads.
- `make AUTO_DEPS=0` compiles the modular C11 driver in under 2 seconds.
- On the 6-core ServerBreaker Extreme Benchmark, ZNNLM achieves `4621.69 ms` total with 384-bit `EXACT` parity, outperforming C++ (`5669.70 ms`) and C (`5951.58 ms`).

## Common Termux Tips

- Always pass `PREFIX=$PREFIX` to `make install` so binaries install into `/data/data/com.termux/files/usr/bin`.
- Never execute binaries from `/sdcard` or `/storage/emulated/0` (Android mounts shared storage `noexec`). Keep working directories under `$HOME` (`~`).

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
