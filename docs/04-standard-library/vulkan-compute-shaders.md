# Vulkan SPIR-V Compute Pipeline Guide

<p align="center">
  <img src="../../assets/znnlm-gpu-compute.jpg" alt="ZNNLM Vulkan Compute Architecture" width="100%">
</p>

[Documentation Hub](../README.md) | [Previous: Z3 Strict Mode vs. Relaxed Mode](../03-z3-formal-verification/strict-vs-relaxed-mode.md) | [Next: Private Staging and TOCTOU Defense](../05-architecture/staging-and-toctou-defense.md)

**Section:** 04 Standard Library  
**Applies to:** ZNNLM 1.1.0

<p align="center">
  <img src="../assets/svg/znnlm-gpu-scheduler-flow.svg" alt="Vulkan SPIR-V Compute Pipeline Guide" width="100%">
</p>

How `lib/std/znnlm_gpu.zig` validates SPIR-V 1.0 magic headers, enforces 256 MB buffer ceilings, and caches Vulkan compute sessions without requiring the Vulkan SDK.

## Zero-SDK Dynamic Loading

`znnlm_gpu.zig` resolves `libvulkan.so.1` / `libvulkan.so` via `dlopen` at runtime, binding only the exact compute dispatch symbols needed (`vkCreateInstance`, `vkCreateComputePipelines`, `vkQueueSubmit`, `vkWaitForFences`).

## Security Validation

- Rejects any SPIR-V shader whose length is not 4-byte aligned or lacks magic `0x07230203`.
- Enforces a 10-second finite fence timeout to prevent GPU hang denial-of-service.
- Caps storage buffer allocations at `256 MB` fail-closed.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
