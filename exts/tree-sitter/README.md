# tree-sitter-cyber

Tree-sitter grammar for Cyber 0.4 (the `soomtong/cyber` fork). The rules follow
`src/tokenizer.zig` and `src/parser.zig` of this repository.

## Origin

The earlier [tree-sitter-cyber](https://github.com/instance-id/tree-sitter-cyber) by
@instance-id targets the 2023 syntax (`func`, `var x = 1`, `import`, `object`). That
repository declares the MIT license in `Cargo.toml` and has no `LICENSE` file. This
grammar is a rewrite for the current syntax. It keeps the same project layout: an
external indentation scanner, `queries/highlights.scm`, `locals.scm` and `tags.scm`.
Both copyright notices are in `LICENSE`.

## Files

| Path | Content |
| --- | --- |
| `grammar.js` | Grammar rules |
| `src/scanner.c` | External scanner. Emits NEWLINE, INDENT and DEDENT. |
| `queries/*.scm` | Highlights, locals, tags and indents |
| `test/corpus/*.txt` | Parse tests |
| `tree-sitter.json` | Language metadata (`*.cy`, scope `source.cyber`) |

`src/parser.c` is about 12 MB and is not committed. Generate it before you build.

## Build

Requires `tree-sitter` CLI 0.25 or later.

```sh
cd exts/tree-sitter
tree-sitter generate
tree-sitter test
tree-sitter build            # writes cyber.dylib / cyber.so
tree-sitter build --wasm     # writes tree-sitter-cyber.wasm
```

Parse a file:

```sh
tree-sitter parse ../../examples/account.cy
tree-sitter highlight --scope source.cyber ../../examples/account.cy
```

## Neovim

[cyber.nvim](https://github.com/soomtong/cyber.nvim) carries a copy of `grammar.js`, `src/scanner.c` and
the queries, and builds the parser itself. nvim-treesitter is not needed. See
[exts/vim/README.md](../vim/README.md#neovim).

The copy does not follow this folder by itself. After a change of the grammar or of a query, commit it
here and run this in a checkout of cyber.nvim. It copies the files, records the commit in
`grammar/SOURCE` and runs the tests of the plugin.

```sh
task sync -- ~/path/to/cyber
```

## Coverage

Every `.cy` file in this repository that the compiler parses (417 files, checked
with `cyber fmt --check`) parses without an error node. The remaining 28 files are
tests that expect a parse error (`*_error.cy`, `src/test/syntax/`) or files that
still use the old syntax (`var a = 1`, `func`). Last checked for Cyber 0.4.6.

Known differences from the compiler parser:

- A lone identifier in a parameter list is read as a parameter name. In
  `fn(int) -> bool` the `int` is a name, not a type.
- Call arguments must be separated by commas. The compiler also accepts a line
  end as a separator.
- A single statement after `:` inside an expression (lambda body, `?else:`,
  `!else:`) can only be `return`, `break`, `continue`, `pass`, `yield`, an
  expression or an assignment. The compiler accepts any statement there.
- `-` directly before `fn`, `type`, `const`, `global` or `use` at the start of a
  statement is always read as visibility, like the compiler.
- `E!T` (a result with an error set) after a name, `->` or in a field must have
  `!` right after `E`: `a !T` is a parameter `a` of type `!T`. The compiler also
  reads `E !T` as `E!T` there.
- Inside an expression (`Future[E!T]`, `?E!T`, `type R = E!T`) `E!T` is read
  the way the compiler reads it in a value: `T` must start with a name, `void`,
  `?`, `&`, `^`, `[]` or `[N]`, so `xs![0]` and `r!%n` unwrap. `E!%T` is read only
  directly after a name or `->`, not inside `Future[...]` or `?...`.
