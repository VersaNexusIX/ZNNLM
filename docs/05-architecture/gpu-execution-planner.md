# Heterogeneous GPU ExecutionPlanner

[Documentation Hub](../README.md) | [Previous: ELF Binary Hardening and 64B PT_TLS](../05-architecture/elf-hardening-and-tls.md) | [Next: Security Threat Model](../06-security-and-red-teaming/threat-model.md)

**Section:** 05 Architecture  
**Applies to:** ZNNLM 1.1.0

<p align="center">
  <img src="../assets/svg/znnlm-gpu-scheduler-flow.svg" alt="Heterogeneous GPU ExecutionPlanner" width="100%">
</p>

Mathematical cost model behind `ExecutionPlanner` in `lib/std/znnlm_gpu.zig`, including EWMA throughput calibration, decomposed GPU latency, and memory budget gating.

## Decomposed Latency Model

Dispatching small workloads to a GPU is slower than running them on CPU SIMD due to command buffer submission and PCIe/unified memory transfer overhead. `ExecutionPlanner` models total GPU time as:

`est_gpu_us = dispatch_overhead_us + transfer_us(bytes) + kernel_compute_us(N, kernel_class)`

GPU execution is selected if and only if:

1. Vulkan session is active and SPIR-V validation passed.
2. Buffer size satisfies `bytes <= 256 MB` (fail-closed OOM protection).
3. `est_gpu_us * 1.05 < est_cpu_best_us` (strict 5% safety margin prevents thrashing).

After each run, `observe(target, actual_us)` updates the per-kernel EWMA rate so the scheduler automatically adapts to desktop discrete GPUs and mobile Adreno/Mali/PowerVR GPUs alike.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
