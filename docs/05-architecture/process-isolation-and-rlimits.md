# Subprocess Isolation and Resource Limits

[Documentation Hub](../README.md) | [Previous: Private Staging and TOCTOU Defense](../05-architecture/staging-and-toctou-defense.md) | [Next: Supply Chain Security and SHA-256 Manifest](../06-security-and-red-teaming/supply-chain-and-manifest.md)

**Section:** 05 Architecture  
**Applies to:** ZNNLM 1.1.0

Why ZNNLM bans `system()` and `popen()`, using direct `fork`/`execv`/`waitpid` with bounded termination and POSIX resource limits.

## Zero Shell Execution

Every external tool (`z3`, `zig`, `nim`, `gcc`) is invoked strictly via `execv()` with a resolved absolute path and explicit `argv[]` array. Shell metacharacters (`;`, `|`, `$()`, backticks) in filenames or arguments can never execute commands.

## Bounded Process Termination

If a compiler or solver subprocess exceeds its wall-clock budget, `terminate_child_bounded()` sends `SIGTERM`, waits briefly, and escalates to `SIGKILL` to prevent zombie or runaway processes.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
