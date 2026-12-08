# ZNNLM Examples

Each example is self-contained and runs directly with `znnlm run` or verifies formally with `znnlm verify`.

| Example | Focus | Run Command |
| :--- | :--- | :--- |
| `hello_merge.zn` | Zig + Nim FFI bridge with contracts | `znnlm run examples/hello_merge.zn` |
| `clean_grammar_demo.zn` | Unified `use`, `invariant`, `Rational`, `print` | `znnlm run examples/clean_grammar_demo.zn` |
| `z3_formal_proof.zn` | Compile-time Z3 SMT contract verification | `znnlm verify examples/z3_formal_proof.zn` |
| `z3_strict_suite.zn` | Exact integer bit-widths, real/scientific notation, shifts, ternary | `znnlm verify examples/z3_strict_suite.zn` |
| `z3_native_solver.zn` | Runtime Z3 calls via native `use z3` library | `znnlm run examples/z3_native_solver.zn` |
| `render_and_extreme_math.zn` | 3D raytraced sphere (`use gfx`) + verified interval/Neumaier math | `znnlm run examples/render_and_extreme_math.zn` |
| `math_scientific_suite.zn` | `Rational`, `Dual128`, `f128` linear solver, FFT, Curve25519 | `znnlm run examples/math_scientific_suite.zn` |
| `gpu_parallel_compute.zn` | Vulkan compute, SIMD, and Futex thread pool | `znnlm run examples/gpu_parallel_compute.zn` |
| `flight_sim.zn` | Real-time numerical simulation with contracts | `znnlm run examples/flight_sim.zn` |
| `impossible_znnlm.zn` | High-precision stress test | `znnlm run examples/impossible_znnlm.zn` |
