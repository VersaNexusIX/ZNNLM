# Getting Started with ZNNLM 1.1.0

## Build and Install

On Linux, macOS, BSD, or Android (Termux):

```bash
make install PREFIX=$PREFIX
```

On standard Linux/macOS without `$PREFIX` set:

```bash
make install
```

During `make`, ZNNLM checks for `z3`, `zig`, and `nim`, installing missing tools via the host package manager (`pkg`, `apt-get`, `dnf`, `pacman`, `brew`, or `apk`) and falling back to source builds when needed. Pass `AUTO_DEPS=0` for offline environments.

`make install` installs the `znnlm` binary to `$(PREFIX)/bin/znnlm` and the native system libraries (`sys`, `math`, `gpu`, `gfx`, `z3`) to `$(PREFIX)/lib/znnlm/`.

## Verify Installation

```bash
znnlm doctor
znnlm gpu
znnlm verify examples/z3_strict_suite.zn
znnlm run examples/render_and_extreme_math.zn
```
