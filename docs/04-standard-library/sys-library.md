# use sys: System Primitives

<p align="center">
  <img src="../../assets/znnlm-stdlib-modules.jpg" alt="ZNNLM Five Installed System Libraries" width="100%">
</p>

[Documentation Hub](../README.md) | [Previous: Standard Library Overview](../04-standard-library/overview.md) | [Next: use math: Scientific and Exact Math](../04-standard-library/math-library.md)

**Section:** 04 Standard Library  
**Applies to:** ZNNLM 1.1.0

Reference for `lib/std/znnlm_sys.zig`: high-resolution monotonic timing, bounded memory allocation, hardware-accelerated CRC32C, and safe parsing/compression.

## Key Functions

- `sys.nowNs() u64`: Monotonic nanosecond clock (direct Linux `clock_gettime` syscall on Linux/Android).
- `sys.nowMs() f64`: Monotonic millisecond clock for benchmarking and telemetry.
- `sys.MAX_SAFE_ALLOC_BYTES`: Hard 256 MB allocation ceiling (`256 * 1024 * 1024`).
- `sys.crc32c(data)`: Hardware ARM64 `crc32cx`/`crc32cb` instructions with Slicing-by-8 fallback.
- `sys.parseU64Safe(slice)`: Overflow-checked unsigned integer parser.
- `sys.rleCompressSafe` / `sys.rleDecompressSafe`: Fail-closed bounded run-length codec.

## Example

```zig
use sys

fn main() void {
    const t0 = sys.nowMs();
    var acc: u64 = 0;
    for (0..10000) |i| acc += i;
    print("acc={d} in {d:.3} ms\n", .{ acc, sys.nowMs() - t0 });
}
```

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
