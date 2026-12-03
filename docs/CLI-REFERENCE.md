# ZNNLM 1.0.0 CLI Reference

## Synopsis

```text
znnlm [command] [arguments]
ZNNLM [command] [arguments]
```

Running `znnlm` or `ZNNLM` without arguments displays the ASCII Home screen and full command menu.

## Commands

| Command | Arguments | Exit Codes | Behavior |
|---|---|---|---|
| `build` | `<file.zn> [out]` | `0` success, `1` error | Runs all 4 stages and emits a hardened native executable (default output: `znnlm_app`). |
| `run` | `<file.zn>` | Child exit code | Runs all 4 stages into `.znnlm-cache/run_bin` and executes immediately. |
| `check` | `<file.zn>` | `0` valid, `1` error | Parses imports, contracts, and security policy without invoking the native linker. |
| `emit` | `<file.zn>` | `0` success, `1` error | Prints generated Zig Core source to stdout. |
| `init` | `[file.zn]` | `0` success, `1` error | Writes a minimal starter `.zn` file (default: `main.zn`). |
| `doctor` | none | `0` | Reports availability of `zig`, `nim`, `z3`, `gcc`, and `cmake`. |
| `clean` | none | `0` | Removes `.znnlm-cache` and `znnlm_app`. |
| `version` | none | `0` | Prints `ZNNLM 1.0.0`. Also accepts `--version` and `-v`. |
| `help` | none | `0` | Displays Home screen and usage. Also accepts `--help` and `-h`. |

## Make Variables

- `PREFIX` — Installation prefix for `make install` (default `/usr/local`; Termux sets `$PREFIX` automatically).
- `CC` — C11 compiler for building the driver (default `gcc`).
