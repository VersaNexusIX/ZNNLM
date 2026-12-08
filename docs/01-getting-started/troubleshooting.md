# Troubleshooting Guide

[Documentation Hub](../README.md) | [Previous: Offline Builds and Single-Binary Mode](../01-getting-started/offline-and-single-binary.md) | [Next: Syntax and Unified Grammar](../02-language/syntax-and-grammar.md)

**Section:** 01 Getting Started  
**Applies to:** ZNNLM 1.1.0

Diagnose and resolve common build, linker, Z3 verification, Landlock sandbox, and Termux environment issues quickly.

## Common Errors and Solutions

| Symptom | Root Cause | Resolution |
| :--- | :--- | :--- |
| `LibCRuntimeNotFound` during Zig compile | Missing libc headers or mismatched Termux prefix | Run `znnlm run` (ZNNLM auto-pins Bionic/glibc headers) or verify `PREFIX` |
| `Landlock LSM unavailable` | Container or older kernel lacks Landlock LSM | Pass `--allow-no-landlock` to `znnlm run` or use `znnlm build` |
| `Z3 SMT Solver: counterexample` | A contract, overflow, or division-by-zero check can be violated | Inspect the printed model, add `requires(...)` bounds, or fix the formula |
| `Z3 SMT Solver not found` | `z3` binary is not in `PATH` | Run `make install-z3` or `pkg install z3` / `apt-get install z3` |
| `LD_PRELOAD` / `LD_PROFILE` rejected | Environment loader injection detected | Unset `LD_PRELOAD`, `LD_LIBRARY_PATH`, and `LD_PROFILE` before invoking `znnlm` |
| `Permission denied` running binary on Termux | Output placed inside `/sdcard` (`noexec` mount) | Move project to `$HOME` (`~/project`) |

## Diagnostic Checklist

Run these three commands when filing a bug report:

```bash
znnlm version
znnlm doctor
make arch
```

Include the exact `.zn` snippet and stderr output so maintainers can reproduce the issue deterministically.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
