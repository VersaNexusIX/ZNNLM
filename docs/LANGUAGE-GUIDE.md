# ZNNLM 1.1.0 Language Guide

## Native System Libraries

Import installed system modules from any directory without copying files:

```zig
use sys
use gpu
use math
```

- **`sys`**: `nowNs()`, `nowMs()`, `alloc(T, n)`, `dealloc(ptr)`, `splitmix64(&rng)`, `skipSpaces(buf, n)`.
- **`gpu`**: `cpuCount()`, `ThreadPool`, `VulkanCompute`, `VulkanSession`, `ExecutionPlanner`, `arx32Simd4`, `fp32PolySimd4`, `validateSpirv`, `validateBufferSize`.
- **`math`**: `Rational`, `Dual128`, `newtonRootF128`, `simpsonIntegrateF128`, `solveLinearF128`, `Complex64`, `fftInPlace`, `Crc32cSlice8`, `mulMod25519Fast`, `powMod25519Fast`, `parseU64Safe`, `rleCompressSafe`, `rleDecompressSafe`.

## Contracts & Multi-Language Imports

```zig
import zig "local_helper.zig"
import nim "rules.nim"

pub fn main() void {
    const x: i64 = 21;
    requires(x > 0);
    const out = x * 2;
    ensures(out == 42);
}
```
