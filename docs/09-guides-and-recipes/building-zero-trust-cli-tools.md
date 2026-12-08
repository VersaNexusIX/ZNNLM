# Recipe: Building Zero-Trust CLI Tools

[Documentation Hub](../README.md) | [Previous: Recipe: Building 3D Terminal Renderers](../09-guides-and-recipes/building-3d-terminal-renderers.md) | [Next: Recipe: Writing Verifiable Financial Code](../09-guides-and-recipes/writing-verifiable-financial-code.md)

**Section:** 09 Guides and Recipes  
**Applies to:** ZNNLM 1.1.0

Best practices for authoring hardened native CLI utilities in ZNNLM with strict input validation, bounded memory, and reproducible ELF output.

## Zero-Trust CLI Principles

1. **Validate all bounds upfront with `requires(...)`**: Reject invalid parameters before allocation or arithmetic.
2. **Use `sys.parseU64Safe` and `sys.MAX_SAFE_ALLOC_BYTES`**: Never trust external numeric inputs for buffer sizing.
3. **Verify with `znnlm verify` and `znnlm build`**: Produce standalone `PIE` + `Full RELRO` + `NX` binaries with zero runtime dependencies beyond libc.

## Further Reading

- [ZNNLM Documentation Hub](../README.md)
- [CLI Reference](../CLI-REFERENCE.md)
- [Grammar Specification](../ZNNLM_GRAMMAR.md)
- [Examples Catalog](../../examples/README.md)
