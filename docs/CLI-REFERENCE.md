# ZNNLM 1.1.0 CLI Reference

| Command | Description |
| :--- | :--- |
| `znnlm run <file.zn>` | Verify with Z3, compile, and run a `.zn` program. |
| `znnlm build <file.zn> [out]` | Build a standalone native binary (`PIE`, `NX`, `Full RELRO`). |
| `znnlm verify <file.zn>` | Run compile-time Z3 SMT Solver verification on contracts and library calls. |
| `znnlm check <file.zn>` | Validate syntax, imports, and contracts without linking. |
| `znnlm emit <file.zn>` | Print generated Zig source to stdout. |
| `znnlm gpu` | Probe Vulkan, OpenCL, OpenGL/ES, CUDA, ROCm HIP, Metal, and CPU threads. |
| `znnlm doctor` | Check installed toolchain components (`gcc`, `z3`, `zig`, `nim`). |
| `znnlm init [file.zn]` | Generate a minimal starter `.zn` file (defaults to `main.zn`). |
| `znnlm clean` | Remove `.znnlm-cache` and temporary build outputs. |
| `znnlm version` | Print the installed ZNNLM version (`1.1.0`). |

## Environment Variables

- `ZNNLM_Z3_RELAXED=1`: Allow compilation to continue if Z3 returns `unknown` on a complex nonlinear goal.
- `AUTO_DEPS=0`: Skip automatic dependency installation during `make` (for offline builds).
- `EMBED_ZIG=1`: Link the in-tree `stage1/zig1.wasm` compiler into a single `znnlm` binary (`make unified`).
