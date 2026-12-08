# OS Sandboxing (Linux, Android, BSD)

[Documentation Hub](../README.md) | [Previous: Static Security Scanner Rules](../06-security-and-red-teaming/security-scanner-rules.md) | [Next: Red Team Attack Catalog (90+ Test Cases)](../06-security-and-red-teaming/red-team-attack-catalog.md)

**Section:** 06 Security and Red Teaming  
**Applies to:** ZNNLM 1.1.0

How ZNNLM isolates compiler subprocesses and `znnlm run` child binaries using Linux Landlock LSM, Android Bionic controls, and POSIX resource limits.

## Linux (`znnlm_drv_sandbox_linux.c`)

- Applies Landlock LSM rulesets restricting filesystem access to explicitly allowlisted paths.
- Enforces `RLIMIT_CPU`, `RLIMIT_FSIZE`, and `RLIMIT_AS` caps on compiler stages and Z3 solver runs.
- Fails closed if Landlock is unavailable unless `--allow-no-landlock` is passed explicitly.

## Android ARM64 (`znnlm_drv_sandbox_android.c`)

- Respects SELinux non-root constraints on Android Termux without attempting privileged syscalls.
- Enforces POSIX `setrlimit` bounds and private `0700` staging directories inside `.znnlm-cache/`.

## macOS / BSD (`znnlm_drv_sandbox_bsd.c`)

- Applies POSIX `setrlimit` bounds, `O_NOFOLLOW` descriptor hygiene, and sanitized environment variables.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
