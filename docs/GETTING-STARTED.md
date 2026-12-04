# Getting Started with ZNNLM 1.1.0

## Build & Install (Linux / Android Termux)

```bash
make install
```

This compiles the hardened `znnlm` driver and installs both the executable (`$(PREFIX)/bin/znnlm`) and the system libraries (`$(PREFIX)/lib/znnlm/znnlm_{sys,gpu,math}.zig`).

## Verify Installation

```bash
znnlm --version
znnlm gpu
znnlm run examples/math_scientific_suite.zn
znnlm run examples/gpu_parallel_compute.zn
```
