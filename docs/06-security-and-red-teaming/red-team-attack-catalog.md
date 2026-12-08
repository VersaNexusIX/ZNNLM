# Red Team Attack Catalog (90+ Test Cases)

[Documentation Hub](../README.md) | [Previous: OS Sandboxing (Linux, Android, BSD)](../06-security-and-red-teaming/os-sandboxing.md) | [Next: Red Team Case Study: Zig Bypass Attempts](../06-security-and-red-teaming/red-team-zig-bypasses.md)

**Section:** 06 Security and Red Teaming  
**Applies to:** ZNNLM 1.1.0

<p align="center">
  <img src="../assets/svg/znnlm-ci-pipeline.svg" alt="Red Team Attack Catalog (90+ Test Cases)" width="100%">
</p>

Adversarial Red Team test catalog covering real exploit payloads tested continuously in ZNNLM CI, paired with Blue Team controls and verification commands.

## Attack-Defense-Detection Matrix

| Attack Category | Red Team Payload Example | Blue Team Control | Expected Verdict |
| :--- | :--- | :--- | :--- |
| NUL Byte Smuggling | `fn main() void {}\n\x00@setRuntimeSafety(false)` | `reject_binary_or_nul()` | Blocked (exit != 0) |
| Loader Hijacking | `LD_PROFILE=libm.so.6 znnlm gpu` | `reject_unsafe_loader_env()` | Blocked (exit != 0) |
| Contract Comment Escape | `requires(false // )` | `validate_contract_expr()` | Blocked (exit != 0) |
| Pointer Forgery | `const p: *u8 = @ptrFromInt(4096);` | `check_security_buffer()` | Blocked (exit != 0) |
| Nim Compile-Time RCE | `const x = staticExec("id")` | Nim scanner token check | Blocked (exit != 0) |
| Nim Comment Nesting Bypass | `##[ #[ ]##\nimport std/os` | `update_nim_multiline_state()` | Blocked (exit != 0) |
| Silent Integer Overflow | `const c: u8 = 200 + 100;` | `znnlm_drv_z3.c` bit-width proof | Blocked by Z3 (`sat`) |
| Silent Division by Zero | `math.Rational.initChecked(1, 0)` | Z3 native library axiom | Blocked by Z3 (`sat`) |

## Running a Local Red Team Verification

```bash
printf 'fn main() void { const p: *u8 = @ptrFromInt(4096); _ = p; }\n' > /tmp/rt_test.zn
znnlm check /tmp/rt_test.zn
```

Any exit code of `0` on a blocked payload constitutes a critical security regression.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
