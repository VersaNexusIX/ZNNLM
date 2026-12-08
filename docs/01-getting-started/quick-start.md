# Quick Start Tutorial

[Documentation Hub](../README.md) | [Previous: Installation Guide](../01-getting-started/installation.md) | [Next: Android ARM64 (Termux) Guide](../01-getting-started/android-termux-guide.md)

**Section:** 01 Getting Started  
**Applies to:** ZNNLM 1.1.0

<p align="center">
  <img src="../assets/svg/znnlm-z3-verification-flow.svg" alt="Quick Start Tutorial" width="100%">
</p>

Write, formally verify, compile, and execute your first ZNNLM 1.1.0 program in under two minutes. This walkthrough is designed for beginners who have never used Zig, Nim, or SMT solvers before.

## Step 1: Create a Starter File

Use the built-in generator to create a clean starter module:

```bash
znnlm init hello.zn
```

ZNNLM writes a minimal, contract-verified program to `hello.zn`:

```zig
fn main() void {
    const x: i64 = 21;
    requires(x > 0);
    const out: i64 = x * 2;
    invariant(out > 0);
    ensures(out == 42);
    print("ZNNLM 1.1.0 ready: {d}\n", .{out});
}
```

## Step 2: Run Formal Verification

Before compiling any machine code, ask Z3 to mathematically prove every contract, integer bound, and arithmetic invariant:

```bash
znnlm verify hello.zn
```

If every assertion holds for all valid inputs within its declared bit-width, ZNNLM prints the number of proved obligations and exits with status `0`.

## Step 3: Compile and Run

```bash
znnlm run hello.zn
```

You will see the four compilation stages (`Parser`, `Z3 SMT Solver`, `Zig Compilation`, and `Native Linker`), followed by the program output:

```text
ZNNLM 1.1.0 ready: 42
```

## Step 4: Trigger a Real Z3 Counterexample

To see how Z3 protects your code before execution, change `ensures(out == 42);` to `ensures(out == 43);` and run `znnlm verify hello.zn`. ZNNLM immediately rejects the build and prints the counterexample model showing `x = 21` and `out = 42`.

## Step 5: Build a Standalone Binary

```bash
znnlm build hello.zn ./hello_app
./hello_app
```

The resulting executable is a hardened PIE binary with Full RELRO and a non-executable stack.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
