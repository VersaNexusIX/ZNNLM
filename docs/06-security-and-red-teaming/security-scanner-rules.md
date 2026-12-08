# Static Security Scanner Rules

[Documentation Hub](../README.md) | [Previous: Security Threat Model](../06-security-and-red-teaming/threat-model.md) | [Next: OS Sandboxing (Linux, Android, BSD)](../06-security-and-red-teaming/os-sandboxing.md)

**Section:** 06 Security and Red Teaming  
**Applies to:** ZNNLM 1.1.0

Complete catalog of lexical and AST-level blocks enforced by `src/driver/znnlm_drv_secscan.c` across both Zig and Nim inputs.

## Universal Input Rules

- Rejects any raw `NUL` (`0x00`) byte to prevent C-string truncation smuggling.
- Rejects C1 terminal control bytes (`0x80..0x9F`, including `0x9B` CSI) to prevent terminal escape injection.
- Rejects path traversal (`..`), leading `-` argument injection, and non-regular/symlinked inputs (`O_NOFOLLOW`).

## Blocked Zig Surface

- FFI / Raw C escape: `@cImport`, `@cInclude`, `@extern`, `export fn`
- Unsafe pointer casts: `@ptrFromInt`, `@intFromPtr`, `@ptrCast`, `@constCast`, `@bitCast` (pointer/union), `@Pointer`, `@Union`, `@Type`, `allowzero`, `[*c]`, `[*:0]`, `.ptr`
- Direct OS / FS bypass: `std.fs`, `std.os`, `std.process`, `std.c`, `std.Io`, `@field(std, ...)`, raw identifier `std.@"process"`
- Safety disabling: `@setRuntimeSafety(false)`, `@disableInstrumentation`, `linksection(".init_array")`, `@setEvalBranchQuota`

## Blocked Nim Surface

- Compile-time execution: `staticExec`, `gorge`, `gorgeEx`, `currentSourcePath`
- Dangerous pragmas: `exportc`, `codegenDecl`, `emit`, `define: danger`, `header`
- Raw memory / GC bypass: `cast`, `copyMem`, `allocImpl`, `c_malloc`, `unsafeNew`, `GC_disable`, `GC_disableOrc`, `newSeqUninit`, `nimZeroMem`
- OS / I/O imports: `import os`, `std/files`, `std/tempfiles`, `lines`, `readLines`, `quit`, `c_printf`, `c_signal`

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
