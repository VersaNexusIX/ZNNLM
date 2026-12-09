# use gpu: SIMD, ThreadPool, and Vulkan Compute

<p align="center">
  <img src="../../assets/znnlm-gpu-compute.jpg" alt="ZNNLM Parallel GPU Compute Monolith" width="100%">
</p>

[Documentation Hub](../README.md) | [Previous: use math: Scientific and Exact Math](../04-standard-library/math-library.md) | [Next: use gfx: Native 2D and 3D Software Renderer](../04-standard-library/gfx-library.md)

**Section:** 04 Standard Library  
**Applies to:** ZNNLM 1.1.0

<p align="center">
  <img src="../assets/svg/znnlm-gpu-scheduler-flow.svg" alt="use gpu: SIMD, ThreadPool, and Vulkan Compute" width="100%">
</p>

Reference for `lib/std/znnlm_gpu.zig`: hybrid Spin-Then-Futex thread pooling, 4-wide NEON/AVX SIMD, cached Vulkan SPIR-V 1.0 compute sessions, and the adaptive EWMA ExecutionPlanner.

## Three Execution Tiers

1. **`CPU_SINGLE`**: Zero-overhead scalar/SIMD execution for small workloads where dispatch latency outweighs parallelism.
2. **`CPU_SIMD_PARALLEL`**: Hybrid Spin-Then-Futex `ThreadPool` (0% idle CPU, all online cores active) paired with `@Vector(4, u32)` / `@Vector(4, f32)` SIMD kernels.
3. **`GPU_VULKAN`**: Persistent cached `VulkanSession` loaded dynamically via `dlopen` (zero SDK headers required), executing validated SPIR-V 1.0 shaders with hardware `VK_QUERY_TYPE_TIMESTAMP` profiling and a 10-second finite fence timeout.

## Adaptive Cost-Model Scheduler

`ExecutionPlanner` maintains per-kernel (`integer_alu`, `fp32_compute`, `memory_bound`) EWMA latency calibration, enforces a `<= 256 MB` fail-closed buffer cap, and dispatches to Vulkan GPU strictly when `est_gpu_us * 1.05 < est_cpu_best_us`.

## Probing Hardware

```bash
znnlm gpu
znnlm run examples/gpu_parallel_compute.zn
```

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
