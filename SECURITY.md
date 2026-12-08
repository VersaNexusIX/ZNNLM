# Security Policy

## Supported Versions

| Version | Supported |
|---|---|
| `1.1.x` | Yes |
| `1.0.x` | Security fixes |

## Reporting a Vulnerability

Please report security issues privately through GitHub Security Advisories:

- https://github.com/VersaNexusIX/ZNNLM/security/advisories/new

Include reproduction steps, affected platform/architecture, and expected versus observed behavior. Do not open public issues for undisclosed vulnerabilities.

## Privilege Boundary and Deployment

- Never install the `znnlm` binary with `setuid`, `setgid`, or elevated Linux file capabilities (`setcap`).
- Dynamic loaders (`ld.so`) cache `LD_LIBRARY_PATH` at process startup before `main()` runs; run `znnlm` only with a clean user environment.

## Runtime Sandbox Parity (`znnlm run` vs `znnlm build`)

- Both `znnlm run` and standalone binaries produced by `znnlm build` enforce a 33-syscall seccomp-BPF denylist covering process execution (`execve`/`execveat`), debugging (`ptrace`/`process_vm_*`), kernel/namespace manipulation (`bpf`, `io_uring`, `unshare`, `setns`, `mount`, `umount2`, `chroot`, `pivot_root`, `kexec*`, `init_module`, `finit_module`, `keyctl`, `add_key`, `request_key`, `open_by_handle_at`), W^X enforcement (`mprotect`/`pkey_mprotect`, `mmap` W+X, `memfd_create`, `memfd_secret`, SysV `shmget`/`shmat`/`shmctl`/`ipc`), network sockets (`socket`/`socketpair`), and process spawning (`fork`/`vfork`/`clone3`), while allowing idempotent `prctl(PR_SET_DUMPABLE, 0)`.
- `znnlm run` additionally enforces strict `rlimit` caps, write-blocking seccomp rules on `open`/`openat`, and Linux Landlock LSM read-only filesystem isolation (fail-closed on rule/restrict errors, explicit warning on `ENOSYS`/`EOPNOTSUPP`).

## Static Policy Scanner Architecture Roadmap

- The current C driver performs pre-compilation lexical policy scanning (`check_security_buffer`) across `.zn`, `.zig`, and `.nim` inputs. Future releases target migrating policy enforcement from text-level denylist scanning to allowlist-based compiler AST passes (`std.zig.Ast` and Nim AST) to eliminate string-literal false positives and toolchain-version drift.
