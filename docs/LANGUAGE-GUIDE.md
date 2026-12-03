# ZNNLM 1.0.0 Language Guide

## 1. Dual-Ecosystem Imports

Import any local Nim or Zig module directly at the top of a `.zn` file:

```zig
import nim "examples/nim_math.nim"
import zig "examples/zig_math.zig"
```

Exported Nim procedures (`proc name*(...): T`) are automatically wrapped with strict check pragmas (`checks: on`, `boundChecks: on`, `overflowChecks: on`, `rangeChecks: on`, `stackTrace: on`), compiled with `--mm:orc --passC:-fPIC`, and exposed under a namespace matching the file basename (`nim_math.addSafe`). One-time atomic `NimMain()` initialization is injected automatically before every cross-language call.

## 2. Contracts (`requires` & `ensures`)

Declare preconditions and postconditions inline:

```zig
requires(amount > 0 and balance >= amount);
ensures(next_balance == balance - amount);
```

Contract checks remain active in hardened builds and terminate fail-closed with a clear diagnostic if violated.

## 3. Arbitrary Bit-Width Types & `comptime`

Pack exact bit widths directly into machine registers and verify layouts at compile time:

```zig
const WirePacket = packed struct(u64) {
    version: u7,
    account_id: u19,
    shard_id: u13,
    amount: u25,
};
```

Use `comptime` blocks and functions to precompute lookup tables with zero heap allocation (see `examples/impossible_znnlm.zn`).

## 4. Standard Safety Primitives (`lib/std/znnlm.zig`)

- `Distinct(Tag, T)` — Strong nominal wrappers (`UntrustedBytes`, `SafeSql`, `VerifiedUrl`, `Cents`).
- `SafePtr(T)` — Validates non-null, minimum address (`>= 4096`), alignment, canary (`0x5A4E4E4C`), and liveness.
- `AbiSlice(T)` — Bounds-checked cross-ABI slice carrying `HeapOwner` (`zig_allocator`, `nim_orc`, `borrowed_readonly`).
- `LinearBuffer(T)` — Explicit-allocator buffer with move (`sink`) and deterministic `destroy`.
- `validateHttpsEgress` — Blocks loopback and link-local cloud metadata targets (`169.254.169.254`).
