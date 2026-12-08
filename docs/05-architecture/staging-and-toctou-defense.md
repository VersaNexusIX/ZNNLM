# Private Staging and TOCTOU Defense

[Documentation Hub](../README.md) | [Previous: Vulkan SPIR-V Compute Pipeline Guide](../04-standard-library/vulkan-compute-shaders.md) | [Next: Subprocess Isolation and Resource Limits](../05-architecture/process-isolation-and-rlimits.md)

**Section:** 05 Architecture  
**Applies to:** ZNNLM 1.1.0

How `src/driver/znnlm_drv_fs.c` eliminates Time-of-Check to Time-of-Use (TOCTOU) race conditions during compilation.

## Single-Read In-Memory Verification

Instead of scanning a file on disk and later passing its path to a compiler (classic TOCTOU race), ZNNLM:

1. Opens the source with `O_RDONLY | O_NOFOLLOW | O_CLOEXEC`.
2. Verifies `fstat()` reports a regular file under the maximum size cap.
3. Reads the file **once** into a heap buffer.
4. Runs `check_security_buffer()` and `z3_verify_contracts_in_source()` on that exact in-memory buffer.
5. Writes generated files into a private `0700` staging directory (`.znnlm-cache/run-<random>/`) and removes it on exit.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
