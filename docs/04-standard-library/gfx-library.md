# use gfx: Native 2D and 3D Software Renderer

<p align="center">
  <img src="../../assets/znnlm-stdlib-modules.jpg" alt="ZNNLM Five Installed System Libraries" width="100%">
</p>

[Documentation Hub](../README.md) | [Previous: use gpu: SIMD, ThreadPool, and Vulkan Compute](../04-standard-library/gpu-library.md) | [Next: use z3: Native SMT Solver API](../04-standard-library/z3-library.md)

**Section:** 04 Standard Library  
**Applies to:** ZNNLM 1.1.0

Reference for `lib/std/znnlm_gfx.zig`: bounded pixel/depth framebuffers, Bresenham line rasterization, Z-buffer triangles, 3D Phong raytraced spheres, and 24-bit ANSI TrueColor terminal output.

## Core Types and Functions

- `gfx.Color.rgb(r, g, b)` / `gfx.Color.fromFloat(r, g, b)`: 24-bit RGB color constructors (statically range-checked by Z3).
- `gfx.Canvas.init(width, height, pixels, depth)`: Creates a bounded canvas (`1..4096` verified by Z3 and runtime slice length checks).
- `canvas.clear(color)`: Clears color and Z-buffer deterministically.
- `canvas.drawLine(...)`: Bounded Bresenham line rasterizer.
- `canvas.fillTriangleDepth(...)`: Perspective-safe Z-buffer triangle rasterizer.
- `canvas.renderRaytracedSphere(light_dir, accent)`: 3D Phong-shaded raytraced sphere renderer.
- `canvas.renderAnsiHalfBlock()`: Renders 2 vertical pixels per terminal cell using Unicode `▀` and 24-bit ANSI escape sequences.

## Live Demo

```bash
znnlm run examples/render_and_extreme_math.zn
```

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
