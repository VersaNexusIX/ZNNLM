# Getting Started with ZNNLM 1.0.0

## Prerequisites

ZNNLM requires a C11 compiler (`gcc` or Clang) and GNU `make` to build the `./znnlm` driver.

- **Zig & Nim**: If `zig` or `nim` is already in `PATH`, ZNNLM uses it directly. If either is missing, ZNNLM builds it from the bundled local source trees (`CMakeLists.txt` for Zig Core, `nim_core/build_all.sh` for Nim Core) without downloading external installers.
- **Z3 SMT Solver**: If `z3` is absent from `PATH`, ZNNLM asks for interactive confirmation (`[y/N]`) before installing it via the detected system package manager (`pkg`, `apt-get`, `brew`, or `pacman`).

## Build from Source

```bash
git clone https://github.com/VersaNexusIX/ZNNLM.git
cd ZNNLM
make
./ZNNLM doctor
```

## Termux (Android ARM64)

```bash
pkg update && pkg install -y git make clang zig nim z3
git clone https://github.com/VersaNexusIX/ZNNLM.git
cd ZNNLM
make install
znnlm run examples/hello_merge.zn
```

On Termux, `$PREFIX` resolves automatically to `/data/data/com.termux/files/usr`, so `make install` places both `znnlm` and `ZNNLM` directly into your `PATH`.

## First Custom Program

```bash
./znnlm init app.zn
./znnlm check app.zn
./znnlm run app.zn
```
