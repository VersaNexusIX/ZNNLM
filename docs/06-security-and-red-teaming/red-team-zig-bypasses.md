# Red Team Case Study: Zig Bypass Attempts

[Documentation Hub](../README.md) | [Previous: Red Team Attack Catalog (90+ Test Cases)](../06-security-and-red-teaming/red-team-attack-catalog.md) | [Next: Red Team Case Study: Nim Bypass Attempts](../06-security-and-red-teaming/red-team-nim-bypasses.md)

**Section:** 06 Security and Red Teaming  
**Applies to:** ZNNLM 1.1.0

Detailed walkthrough of subtle Zig obfuscation and bypass techniques (comment-split `@import`, raw identifiers, `@Type` pointer synthesis, `linksection`) and how ZNNLM neutralizes each.

## Case 1: Comment-Split Builtin Smuggling

**Red Vector**: Splitting `@import` and `("std")` across a line comment (`@import//x\n("std")`) to evade naive substring scanners.  
**Blue Hardening**: `znnlm_drv_secscan.c` strips comments and whitespace lexically before matching forbidden tokens.

## Case 2: Raw Identifier Reflection

**Red Vector**: Writing `std.@"process"` or `@field(std, "fs")` to hide `std.fs` and `std.process`.  
**Blue Hardening**: Both `@field` and raw `@"..."` member escapes on `std` are unconditionally blocked.

## Case 3: `.init_array` Constructor Injection

**Red Vector**: `const x: u8 linksection(".init_array") = 0;` executes arbitrary code before `main()`.  
**Blue Hardening**: `linksection` is blocked in user `.zn` code.

## Case 4: Nested `pub fn main` Spoofing

**Red Vector**: Defining `const S = struct { pub fn main() void {} };` to bypass top-level entry validation.  
**Blue Hardening**: Brace-depth tracking in `znnlm_drv_compile.c` requires a genuine depth-0 `main` function.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
