# Modular Driver Design (src/driver/)

<p align="center">
  <img src="../../assets/znnlm-ecosystem-grid.jpg" alt="ZNNLM Modular Driver Architecture" width="100%">
</p>

[Documentation Hub](../README.md) | [Previous: Compiler Pipeline Architecture](../05-architecture/compiler-pipeline.md) | [Next: Zero-Zig Native C11 Backend](../05-architecture/c11-fallback-backend.md)

**Section:** 05 Architecture  
**Applies to:** ZNNLM 1.1.0

<p align="center">
  <img src="../assets/svg/znnlm-driver-modules.svg" alt="Modular Driver Design (src/driver/)" width="100%">
</p>

How ZNNLM's C11 driver is structured into 13 isolated single-responsibility modules under `src/driver/` with strict `-Werror` and `gcc -fanalyzer` verification.

## Container Inventory

| Module | Responsibility |
| :--- | :--- |
| `znnlm_drv_core.h` | Shared structs, constants, ANSI monochrome/lime macros, function prototypes |
| `znnlm_drv_env.c` | Loader env rejection (`LD_PRELOAD`, `LD_PROFILE`) and parent env sanitization |
| `znnlm_drv_fs.c` | `O_NOFOLLOW` private staging, safe path checks, allowlisted stdlib resolution |
| `znnlm_drv_proc.c` | `fork`/`execv`/`waitpid` process execution (zero `system()` calls) and stage UI |
| `znnlm_drv_gpu.c` | Dynamic `dlopen` probing for Vulkan, OpenCL, OpenGL/ES, CUDA, ROCm, Metal |
| `znnlm_drv_secscan.c` | Zig and Nim static security policy scanner |
| `znnlm_drv_nim.c` | Nim export parser and safe C ABI wrapper generator |
| `znnlm_drv_z3.c` | Recursive-descent SMT-LIB2 translator, bit-width prover, native library axioms |
| `znnlm_drv_codegen_c.c` | Standalone Zero-Zig native C11 compiler backend |
| `znnlm_drv_compile.c` | Unified grammar parser, embedded Zig1 dispatch, parallel build orchestrator |
| `znnlm_drv_cli.c` | CLI router (`run`, `build`, `verify`, `check`, `emit`, `gpu`, `doctor`, `init`) |
| `znnlm_drv_sandbox_{linux,android,bsd}.c` | Platform-specific Landlock, Bionic, and POSIX sandbox modules |
| `znnlm_drv_win32.c` | Native Win32 driver entrypoint |

`src/znnlm_driver.c` remains as a lightweight compatibility facade for static analyzers such as `gcc -fanalyzer`.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
