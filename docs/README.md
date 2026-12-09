# ZNNLM 1.1.0 Documentation Portal

<p align="center">
  <img src="../assets/znnlm-org-hero.jpg" alt="ZNNLM Dual-Language Monolith" width="100%">
</p>

<p align="center">
  <img src="assets/svg/znnlm-architecture-flow.svg" alt="ZNNLM 1.1.0 Architecture Flow" width="100%">
</p>

Welcome to the official ZNNLM 1.1.0 technical documentation. Every guide is structured for both newcomers and production systems engineers, pairing clean-tech vector diagrams with runnable `.zn` examples, formal Z3 proofs, Red Team security playbooks, and verified hardware benchmarks.

## Visual Architecture and Benchmark Highlights

| Diagram | Description |
| :--- | :--- |
| [Compilation & Verification Flow](assets/svg/znnlm-architecture-flow.svg) | 5-stage fail-closed compiler and Z3 pipeline |
| [7-Domain Offline Benchmark](assets/svg/znnlm-bench-7domain.svg) | Go, Rust, ZNNLM, Nim, Zig, C, C++ comparison |
| [ServerBreaker 6-Core Benchmark](assets/svg/znnlm-bench-serverbreaker.svg) | Extreme 384-bit exact parity benchmark (Rust, ZNNLM, C++, C) |
| [Z3 SMT Solver Engine](assets/svg/znnlm-z3-verification-flow.svg) | SMT-LIB2 translation, bit-width bounds, and native library axioms |
| [Defense-in-Depth Security Rings](assets/svg/znnlm-security-layers.svg) | Five Purple Team security isolation rings |
| [GPU ExecutionPlanner](assets/svg/znnlm-gpu-scheduler-flow.svg) | Adaptive EWMA CPU/SIMD/Vulkan scheduler |
| [GitHub CI & Red Team Pipeline](assets/svg/znnlm-ci-pipeline.svg) | Automated manifest, Red Team, stdlib, and ELF checks |
| [Modular C11 Driver Map](assets/svg/znnlm-driver-modules.svg) | 13 single-responsibility modules under `src/driver/` |

## 01 Getting Started

| Guide | Summary |
| :--- | :--- |
| [Installation Guide](01-getting-started/installation.md) | This guide explains how to build and install ZNNLM 1. |
| [Quick Start Tutorial](01-getting-started/quick-start.md) | Write, formally verify, compile, and execute your first ZNNLM 1. |
| [Android ARM64 (Termux) Guide](01-getting-started/android-termux-guide.md) | ZNNLM 1. |
| [Linux, macOS, and BSD Guide](01-getting-started/linux-macos-bsd-guide.md) | Platform-specific build flags, security sandboxes, and linker hardening behavior across Linux glibc/musl, macOS Darwin, and FreeBSD/OpenBSD/NetBSD. |
| [Offline Builds and Single-Binary Mode](01-getting-started/offline-and-single-binary.md) | How to build and run ZNNLM in air-gapped or offline environments without internet access, using either the Zero-Zig C11 fallback backend or the optional single-binary embedded Zig1 build. |
| [Troubleshooting Guide](01-getting-started/troubleshooting.md) | Diagnose and resolve common build, linker, Z3 verification, Landlock sandbox, and Termux environment issues quickly. |

## 02 Language Reference

| Guide | Summary |
| :--- | :--- |
| [Syntax and Unified Grammar](02-language/syntax-and-grammar.md) | Complete beginner-to-expert reference for ZNNLM 1. |
| [Types, Bit-Widths, and Memory Safety](02-language/types-and-memory.md) | Learn how ZNNLM models exact integer bit-widths, IEEE-754 floating-point types, stack vs. |
| [Variables, Literals, and Control Flow](02-language/variables-and-control-flow.md) | Practical guide to immutable `const` vs. |
| [Functions and Error Handling](02-language/functions-and-errors.md) | How to structure helper functions, propagate errors fail-closed with `try`, and combine error unions with formal contracts. |
| [Contracts: requires, invariant, and ensures](02-language/contracts-requires-ensures.md) | Master Design-by-Contract in ZNNLM: how `requires`, `invariant`, and `ensures` work together at compile time via Z3 and at runtime via ReleaseSafe traps. |
| [Zig Interoperability](02-language/zig-interop.md) | How ZNNLM compiles `. |
| [Nim FFI Auto-Bridge](02-language/nim-ffi-bridge.md) | How ZNNLM automatically parses exported Nim procedures, wraps them in a safe C ABI layer, compiles them in parallel with Zig, and enforces Nim security policies. |
| [Migration Guide: 1.0.x to 1.1.0](02-language/migration-guide.md) | Upgrade existing ZNNLM 1. |
| [Comptime and Generic Programming](02-language/comptime-and-generics.md) | How compile-time execution (`comptime`) enables zero-overhead generic data structures, static matrix dimensions, and specialized numerical kernels in ZNNLM. |
| [Explicit SIMD Vector Programming](02-language/simd-vectors-guide.md) | Write portable 4-wide and 8-wide SIMD kernels in ZNNLM that map directly to ARM64 NEON and x86_64 AVX2 registers. |

## 03 Z3 Formal Verification

| Guide | Summary |
| :--- | :--- |
| [Z3 SMT Solver Overview](03-z3-formal-verification/z3-overview.md) | Understand how ZNNLM integrates Microsoft's Z3 Theorem Prover natively into the compilation pipeline to prove program correctness mathematically before a single instruction runs. |
| [SMT-LIB2 Translation Rules](03-z3-formal-verification/smt-lib2-translation.md) | Exact grammar and operator mapping used by `src/driver/znnlm_drv_z3. |
| [Overflow and Division-by-Zero Proofs](03-z3-formal-verification/overflow-and-divzero-proofs.md) | How ZNNLM automatically synthesizes overflow, underflow, and division-by-zero proof obligations for every typed integer binding without requiring manual annotations. |
| [Native ZNNLM Library Axioms in Z3](03-z3-formal-verification/native-library-axioms.md) | How Z3 connects natively to ZNNLM's own standard libraries (`math`, `gfx`, `sys`) so library preconditions and mathematical postconditions are verified with zero false positives and zero false negatives. |
| [Reading and Fixing Z3 Counterexamples](03-z3-formal-verification/counterexample-debugging.md) | Step-by-step guide for beginners to read SMT-LIB2 counterexample models printed by ZNNLM and fix the underlying bug or missing precondition. |
| [Runtime Z3 via `use z3`](03-z3-formal-verification/runtime-z3-library.md) | Call Z3 directly from running ZNNLM programs using the native `use z3` standard library (`lib/std/znnlm_z3. |
| [Z3 Strict Mode vs. Relaxed Mode](03-z3-formal-verification/strict-vs-relaxed-mode.md) | Understand ZNNLM's default fail-closed Z3 verification policy and when to use `ZNNLM_Z3_RELAXED=1` for nonlinear research prototypes. |

## 04 Standard Library

| Guide | Summary |
| :--- | :--- |
| [Standard Library Overview](04-standard-library/overview.md) | Overview of ZNNLM's five installed native system libraries (`sys`, `math`, `gpu`, `gfx`, `z3`), their allowlisted resolution mechanism, and zero-dependency offline guarantees. |
| [use sys: System Primitives](04-standard-library/sys-library.md) | Reference for `lib/std/znnlm_sys. |
| [use math: Scientific and Exact Math](04-standard-library/math-library.md) | Reference for `lib/std/znnlm_math. |
| [use gpu: SIMD, ThreadPool, and Vulkan Compute](04-standard-library/gpu-library.md) | Reference for `lib/std/znnlm_gpu. |
| [use gfx: Native 2D and 3D Software Renderer](04-standard-library/gfx-library.md) | Reference for `lib/std/znnlm_gfx. |
| [use z3: Native SMT Solver API](04-standard-library/z3-library.md) | Reference for `lib/std/znnlm_z3. |
| [Vulkan SPIR-V Compute Pipeline Guide](04-standard-library/vulkan-compute-shaders.md) | How `lib/std/znnlm_gpu. |

## 05 Architecture

| Guide | Summary |
| :--- | :--- |
| [Compiler Pipeline Architecture](05-architecture/compiler-pipeline.md) | Deep dive into the 5-stage ZNNLM compilation pipeline from single-read source ingestion to atomic ELF binary publication. |
| [Modular Driver Design (src/driver/)](05-architecture/modular-driver-design.md) | How ZNNLM's C11 driver is structured into 13 isolated single-responsibility modules under `src/driver/` with strict `-Werror` and `gcc -fanalyzer` verification. |
| [Zero-Zig Native C11 Backend](05-architecture/c11-fallback-backend.md) | Architecture of `src/driver/znnlm_drv_codegen_c. |
| [Embedded Zig1 Single-Binary Mode](05-architecture/embedded-zig-single-binary.md) | How `make unified` (`EMBED_ZIG=1`) compiles the in-tree `stage1/zig1. |
| [ELF Binary Hardening and 64B PT_TLS](05-architecture/elf-hardening-and-tls.md) | Detailed breakdown of every binary exploit mitigation enforced on ZNNLM output executables and how CI verifies them using `readelf`. |
| [Heterogeneous GPU ExecutionPlanner](05-architecture/gpu-execution-planner.md) | Mathematical cost model behind `ExecutionPlanner` in `lib/std/znnlm_gpu. |
| [Private Staging and TOCTOU Defense](05-architecture/staging-and-toctou-defense.md) | How `src/driver/znnlm_drv_fs. |
| [Subprocess Isolation and Resource Limits](05-architecture/process-isolation-and-rlimits.md) | Why ZNNLM bans `system()` and `popen()`, using direct `fork`/`execv`/`waitpid` with bounded termination and POSIX resource limits. |

## 06 Security and Red Teaming

| Guide | Summary |
| :--- | :--- |
| [Security Threat Model](06-security-and-red-teaming/threat-model.md) | Formal Purple Team threat model defining trust boundaries, attacker capabilities, assets protected, and fail-closed invariants across the ZNNLM compiler and runtime. |
| [Static Security Scanner Rules](06-security-and-red-teaming/security-scanner-rules.md) | Complete catalog of lexical and AST-level blocks enforced by `src/driver/znnlm_drv_secscan. |
| [OS Sandboxing (Linux, Android, BSD)](06-security-and-red-teaming/os-sandboxing.md) | How ZNNLM isolates compiler subprocesses and `znnlm run` child binaries using Linux Landlock LSM, Android Bionic controls, and POSIX resource limits. |
| [Red Team Attack Catalog (90+ Test Cases)](06-security-and-red-teaming/red-team-attack-catalog.md) | Adversarial Red Team test catalog covering real exploit payloads tested continuously in ZNNLM CI, paired with Blue Team controls and verification commands. |
| [Red Team Case Study: Zig Bypass Attempts](06-security-and-red-teaming/red-team-zig-bypasses.md) | Detailed walkthrough of subtle Zig obfuscation and bypass techniques (comment-split `@import`, raw identifiers, `@Type` pointer synthesis, `linksection`) and how ZNNLM neutralizes each. |
| [Red Team Case Study: Nim Bypass Attempts](06-security-and-red-teaming/red-team-nim-bypasses.md) | Detailed walkthrough of Nim lexer edge cases (doc-comment nesting, generalized raw strings, UTF-8 raw string prefixes, uninitialized seqs, GC hooks) audited and patched in ZNNLM. |
| [Purple Team Security Audit Playbook](06-security-and-red-teaming/purple-team-audit-playbook.md) | Repeatable 5-step Purple Team audit workflow for contributors and security engineers verifying new ZNNLM features before release. |
| [Supply Chain Security and SHA-256 Manifest](06-security-and-red-teaming/supply-chain-and-manifest.md) | How `ZNNLM_MERGE_MANIFEST. |

## 07 Benchmarks and CI

| Guide | Summary |
| :--- | :--- |
| [Benchmark Methodology and Parity Rules](07-benchmarks-and-ci/methodology.md) | How ZNNLM benchmarks are designed for fair, reproducible, 100% offline apples-to-apples comparisons with strict bit-exact output parity. |
| [7-Domain Offline Benchmark Results](07-benchmarks-and-ci/7-domain-offline-benchmark.md) | Full verified benchmark comparison across Go, Rust, ZNNLM, Nim, Zig, C, and C++ spanning Enterprise, Security, Data Center, Math, Physics, Pharma, and Bio workloads. |
| [ServerBreaker Extreme Benchmark (1-Core & 6-Core)](07-benchmarks-and-ci/serverbreaker-extreme-benchmark.md) | Verified 1-core and 6-core ARM64 Termux results on the ServerBreaker Extreme 6-domain suite with 384-bit exact bit-parity verification. |
| [Domain Deep Dive: Cryptography and FinTech](07-benchmarks-and-ci/domain-cryptography-and-fintech.md) | Why ZNNLM wins both Cryptography (`747. |
| [Domain Deep Dive: Pharma, Physics, and Math](07-benchmarks-and-ci/domain-pharma-physics-and-math.md) | Analysis of ZNNLM's performance and numerical stability across pharmaceutical pharmacokinetics, N-body/ODE physics, and extreme-precision mathematics. |
| [CI Pipeline and SHA-256 Manifest Verification](07-benchmarks-and-ci/ci-and-manifest-verification.md) | Documentation of `. |
| [Reproducing Benchmarks Offline](07-benchmarks-and-ci/reproducing-benchmarks-offline.md) | Step-by-step instructions to reproduce ZNNLM's offline 7-domain and ServerBreaker benchmarks on your own Linux or Android Termux hardware. |

## 08 Honest Evaluation

| Guide | Summary |
| :--- | :--- |
| [Strengths and Advantages of ZNNLM](08-evaluation/strengths-and-advantages.md) | Evidence-backed analysis of where ZNNLM excels compared to C, C++, Rust, Go, Zig, and Nim. |
| [Limitations and Trade-Offs (Honest Assessment)](08-evaluation/limitations-and-tradeoffs.md) | Transparent engineering evaluation of ZNNLM's current limitations, trade-offs, and situations where another language is a better fit. |
| [Language Comparison Matrix](08-evaluation/language-comparison-matrix.md) | Side-by-side technical comparison of ZNNLM 1. |
| [Production Readiness Checklist](08-evaluation/production-readiness-checklist.md) | Practical engineering checklist for teams evaluating or deploying ZNNLM 1. |
| [Architecture Roadmap (1.1.0 to 2.0)](08-evaluation/roadmap-and-vision.md) | Transparent engineering roadmap outlining planned improvements in SMT coverage, cross-platform builds, and native library expansion. |

## 09 Guides and Recipes

| Guide | Summary |
| :--- | :--- |
| [Recipe: Building Fail-Closed Scientific Solvers](09-guides-and-recipes/building-scientific-solvers.md) | Practical recipe for combining `use math` (`IntervalF64`, `solveLinearGaussPivotF64Checked`, `sumF64NeumaierChecked`) with Z3 contracts to build zero-drift scientific tools. |
| [Recipe: Building 3D Terminal Renderers](09-guides-and-recipes/building-3d-terminal-renderers.md) | Step-by-step guide to creating bounded, Z3-verified 2D/3D software renderers in the terminal using `use gfx`. |
| [Recipe: Building Zero-Trust CLI Tools](09-guides-and-recipes/building-zero-trust-cli-tools.md) | Best practices for authoring hardened native CLI utilities in ZNNLM with strict input validation, bounded memory, and reproducible ELF output. |
| [Recipe: Writing Verifiable Financial Code](09-guides-and-recipes/writing-verifiable-financial-code.md) | How to model integer-cent ledgers, fee calculations, and conservation-of-funds invariants so Z3 proves zero overflow and zero balance leakage. |
| [Contributing and Code Style Guide](09-guides-and-recipes/contributing-and-style-guide.md) | Engineering standards for contributing to ZNNLM: zero-comment minimal C11/Zig code, strict `-Werror` parity across OS targets, manifest hashing, and documentation hygiene. |
| [Frequently Asked Questions (FAQ)](09-guides-and-recipes/faq.md) | Concise answers to the most common questions from newcomers and experienced systems engineers evaluating ZNNLM. |

## Legacy & Reference Documents

- [CLI Reference](CLI-REFERENCE.md)
- [Getting Started](GETTING-STARTED.md)
- [Grammar Specification](ZNNLM_GRAMMAR.md)
- [Language Guide](LANGUAGE-GUIDE.md)
- [Architecture Notes](ZNNLM-Architecture.md)
- [Language Comparison](COMPARISON.md)
- [Benchmark Presentation](ZNNLM-Benchmark-Presentation.md)
