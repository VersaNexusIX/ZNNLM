# Contributing to ZNNLM

Thank you for your interest in contributing to **ZNNLM** (`https://github.com/VersaNexusIX/ZNNLM`).

## Workflow

1. Fork the repository and create a topic branch from `main`.
2. Build and verify locally:
   ```bash
   make
   ./znnlm --version
   ./znnlm check examples/hello_merge.zn
   ./znnlm check examples/flight_sim.zn
   ./znnlm check examples/impossible_znnlm.zn
   ```
3. Open a Pull Request describing the motivation, changes, and verification output.

## Coding Standards

- Keep C11 driver code warning-free under `-std=c11 -O2 -Wall -Wextra -Werror`.
- Keep ZNNLM source modules minimal, self-documenting, and comment-free.
- Do not introduce shell invocation wrappers (`system`, `popen`); use direct process execution (`fork`/`execvp`) with strict path validation.
- All contributions are submitted under the Apache License 2.0 (see `LICENSE`).
