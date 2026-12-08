# Recipe: Building 3D Terminal Renderers

[Documentation Hub](../README.md) | [Previous: Recipe: Building Fail-Closed Scientific Solvers](../09-guides-and-recipes/building-scientific-solvers.md) | [Next: Recipe: Building Zero-Trust CLI Tools](../09-guides-and-recipes/building-zero-trust-cli-tools.md)

**Section:** 09 Guides and Recipes  
**Applies to:** ZNNLM 1.1.0

Step-by-step guide to creating bounded, Z3-verified 2D/3D software renderers in the terminal using `use gfx`.

## Bounded Framebuffer Pattern

Always allocate static or bounded pixel and depth buffers matching `width * height` so Z3 can verify `gfx.Canvas.init(w, h, ...)` bounds at compile time:

```zig
use gfx

var pixels: [48 * 24]gfx.Color = undefined;
var depth: [48 * 24]f32 = undefined;

fn main() !void {
    var canvas = try gfx.Canvas.init(48, 24, &pixels, &depth);
    canvas.clear(gfx.Color.rgb(10, 10, 14));
    canvas.renderRaytracedSphere(.{ .x = -0.6, .y = 0.8, .z = -0.7 }, gfx.Color.rgb(198, 255, 0));
    canvas.renderAnsiHalfBlock();
}
```

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
