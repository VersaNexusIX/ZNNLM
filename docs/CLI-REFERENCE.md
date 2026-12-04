# ZNNLM 1.1.0 CLI Reference

| Command | Description |
| :--- | :--- |
| `znnlm run <file.zn>` | Compile and execute a `.zn` program in `ReleaseSafe` mode. |
| `znnlm build <file.zn> [out]` | Build a hardened standalone native ELF binary (`PIE`, `NX`, `Full RELRO`). |
| `znnlm check <file.zn>` | Validate contracts, imports, and compiler security gates without linking. |
| `znnlm gpu` | Probe Vulkan, OpenCL, CUDA, ROCm HIP drivers and active CPU hardware threads. |
| `znnlm doctor` | Inspect local toolchain availability (`zig`, `nim`, `z3`, `gcc`, `cmake`). |
| `znnlm init <file.zn>` | Create a minimal contract-verified starter `.zn` file. |
| `znnlm version` | Print the installed ZNNLM version (`1.1.0`). |
