# Purple Team Security Audit Playbook

[Documentation Hub](../README.md) | [Previous: Red Team Case Study: Nim Bypass Attempts](../06-security-and-red-teaming/red-team-nim-bypasses.md) | [Next: Benchmark Methodology and Parity Rules](../07-benchmarks-and-ci/methodology.md)

**Section:** 06 Security and Red Teaming  
**Applies to:** ZNNLM 1.1.0

Repeatable 5-step Purple Team audit workflow for contributors and security engineers verifying new ZNNLM features before release.

## Pre-Release Purple Team Checklist

1. **Strict Multi-Platform Compiler Audit**:
   ```bash
   gcc -std=c11 -Wall -Wextra -Werror -Wformat=2 -Wshadow -Wundef -Wcast-qual -O2 -D_FORTIFY_SOURCE=2 -fsyntax-only src/znnlm_driver.c
   gcc -std=c11 -O2 -fanalyzer -Wall -Wextra -Werror -fsyntax-only src/znnlm_driver.c
   ```
2. **Android Modular Cross-Check**: Compile all 11 Android units with `-D__ANDROID__ -Wall -Wextra -Werror -Wcast-qual`.
3. **Zero-NUL and Zero-Comment Hygiene**: Verify zero raw `0x00` bytes across all source files.
4. **Negative Red Team Suite**: Confirm all 91 Zig/Nim/env attack payloads exit non-zero.
5. **Manifest SHA-256 Seal**: Recompute and verify 100% SHA-256 parity in `ZNNLM_MERGE_MANIFEST.json`.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
