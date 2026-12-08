# Reproducing Benchmarks Offline

[Documentation Hub](../README.md) | [Previous: Supply Chain Security and SHA-256 Manifest](../06-security-and-red-teaming/supply-chain-and-manifest.md) | [Next: Architecture Roadmap (1.1.0 to 2.0)](../08-evaluation/roadmap-and-vision.md)

**Section:** 07 Benchmarks and CI  
**Applies to:** ZNNLM 1.1.0

Step-by-step instructions to reproduce ZNNLM's offline 7-domain and ServerBreaker benchmarks on your own Linux or Android Termux hardware.

## Hardware Control Checklist

1. Close background apps and disable battery-saver throttling if testing on mobile ARM64.
2. Run each suite at least 3 times and record the **median** wall-clock milliseconds.
3. Verify `PASS` / `EXACT` parity status on every single row before comparing timings.
4. Record CPU model, core count, OS, and compiler versions (`znnlm version`, `zig version`, `gcc --version`).

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
