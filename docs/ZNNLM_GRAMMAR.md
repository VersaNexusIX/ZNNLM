# ZNNLM 1.1.0 Unified Language Grammar

## 1. Header Directives
Header directives appear at the top of a `.zn` file before the first body declaration. Trailing semicolons are optional.

- System modules (single, comma-separated, or aliased):
  - `use math`
  - `use math, gpu, sys, gfx`
  - `use math as m, sys as s`
- Local module imports (auto-detected by `.nim` / `.zig` extension, optional explicit language tag and `as` alias):
  - `import "nim_math.nim"`
  - `import "nim_math.nim" as nm`
  - `import "zig_math.zig" as zm`
  - Legacy forms `import nim "nim_math.nim"` and `import zig "zig_math.zig"` remain supported.

## 2. Design-by-Contract Statements
All three Hoare-logic contract statements enforce strict expression validation and fail closed at runtime:

- `requires(<bool_expr>)`
- `ensures(<bool_expr>)`
- `invariant(<bool_expr>)`

## 3. Entry Point & Restricted Prelude
- Top-level entry point: `fn main() void { ... }`, `fn main() !void { ... }`, `pub fn main() void { ... }`, or `pub fn main() !void { ... }`.
- Implicit prelude symbols: `print` (`std.debug.print`) and restricted `std` (`std.debug.print`, `std.math`, safe `std.mem` subset).
- Reserved aliases: `std`, `main`, `builtin`, `print`.

## 4. Formal EBNF
```ebnf
zn_file       = { blank_or_comment | header_dir } body ;
header_dir    = use_dir | import_dir ;

use_dir       = "use" ws use_item { "," ws use_item } [ ";" ] ;
use_item      = sys_mod [ ws "as" ws ident ] ;
sys_mod       = "math" | "gpu" | "sys" | "gfx" ;

import_dir    = "import" ws [ ("nim" | "zig") ws ] "\"" rel_path "\"" [ ws "as" ws ident ] [ ";" ] ;
contract_stmt = ("requires" | "ensures" | "invariant") [ ws ] "(" bool_expr ")" [ ";" ] ;
entry_point   = [ "pub" ws ] "fn" ws "main" "(" ")" ws [ "!" ] "void" ws block ;
```
