# Recipe: Writing Verifiable Financial Code

[Documentation Hub](../README.md) | [Previous: Recipe: Building Zero-Trust CLI Tools](../09-guides-and-recipes/building-zero-trust-cli-tools.md) | [Next: Contributing and Code Style Guide](../09-guides-and-recipes/contributing-and-style-guide.md)

**Section:** 09 Guides and Recipes  
**Applies to:** ZNNLM 1.1.0

How to model integer-cent ledgers, fee calculations, and conservation-of-funds invariants so Z3 proves zero overflow and zero balance leakage.

## Integer-Cent Ledger Pattern

Never use `f64` for currency balances. Model balances in minor units (`i64` cents) with explicit conservation contracts:

```zig
fn main() void {
    const sender_before: i64 = 500000;
    const receiver_before: i64 = 120000;
    const amount: i64 = 75000;
    const fee: i64 = 250;

    requires(sender_before >= 0 and receiver_before >= 0);
    requires(amount > 0 and fee >= 0);
    requires(amount + fee <= sender_before);

    const sender_after: i64 = sender_before - amount - fee;
    const receiver_after: i64 = receiver_before + amount;
    const total_before: i64 = sender_before + receiver_before;
    const total_after: i64 = sender_after + receiver_after + fee;

    invariant(sender_after >= 0 and receiver_after >= 0);
    ensures(total_before == total_after);

    print("ledger ok: sender={d}, receiver={d}, fee={d}\n", .{ sender_after, receiver_after, fee });
}
```

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
