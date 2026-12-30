# Cyber for VS Code

Syntax highlighting for `.cy` files and a client for the Cyber language server `cyber-lsp`.

## Features

With the language server running:

* Compile errors as diagnostics while typing. The document is compiled as a program, it is not run.
  Related places (`First declared at:`, the call that expanded a template) are attached to the error.
* Hover: the declaration line of a function or type, the type of a local, a field or an expression, and the
  `--|` doc comment above a declaration.
* Warnings for locals and `use`s that are never used (faded), and a note on each `return`, `break` and
  `continue` that waits for the fibers of a `scope` block before it leaves.
* Quick fixes: the name that a compile error suggests (`Did you mean ...?`), `xs = xs.append(v)` to
  `xs.append(v)`, prefix an unused local with `_`, remove an unused `use`.
* Inlay hints: the inferred type of `x := expr`, `waits for fibers` after a statement that waits, and the parameter
  names before the arguments of a call to a function with two or more parameters.
* Go to Definition, within the document and into the modules it uses. Go to Type Definition from a local, a
  parameter, a field or an expression to the declaration of its type. Go to Implementations from a trait to the types
  that declare it, and from a trait method to the methods that implement it.
* Expand Selection by the structure of the code: the word, the string, each pair of brackets, the line, the
  statement with its block, the blocks around it.
* The path of a `use` statement is a link to the module.
* Find References across the workspace, highlights, and Go to Symbol in Workspace.
* Rename: a local or a parameter in its function, and a function, type, field or constant in every source of the
  workspace. It is refused, with the reason, when a source that has the name does not compile or has it where the
  compiler does not look (a branch of `#if` that was not taken), and for a name of a standard module.
* Semantic highlighting of the names that the compiler resolved.
* Completion: the members after a `.`, the standard modules after `use`, and the names in scope. The likely names come
  first. Signature help inside a call.
* Format Document, the same result as `cyber fmt`.
* Outline (types with their fields, functions, methods, constants, globals) and folding by indentation.

Every syntax error is shown. Once there are none, the main block and each function show their first error.

## Requirements

The release bundles hold `cyber-lsp` next to `cyber`. On Linux and macOS `install.sh` links both into `PATH`,
and on Windows the installer adds their folder to it. Nothing else is needed then. To use a build of your own, build the server from the repository root and
put it in `PATH`, or point `cyber.lsp.path` at it:

```bash
zig build lsp -Doptimize=ReleaseSafe
```

The executable is `zig-out/bin/cyber-lsp`. It has to be the same version as the `cyber` that runs the scripts.

## Manual Install

```bash
npm install
```

```bash
npx vsce package
```

Open VS Code, under Extensions click "Install from VSIX..." and pick the generated package.

## Extension Settings

* `cyber.lsp.enabled`: Start the language server. Default `true`.
* `cyber.lsp.path`: Path of the `cyber-lsp` executable. Empty looks it up in `PATH`, then where the installers put
  it (`Program Files\cyberscript` on Windows, `/usr/local/bin` and the Homebrew folders elsewhere).
* `cyber.path`: Path of the `cyber` executable that "Cyber: Run File" uses. Empty uses the one next to the server,
  then the one in `PATH`.
* `cyber.trace.server`: `messages` or `verbose` logs the messages between the editor and the server.

## Commands

* "Cyber: Run File" saves the file and runs it with `cyber` in a terminal of the editor. It is also the run button
  in the title of the editor.
* "Cyber: Restart Language Server" starts the server again, for example after rebuilding it.
* "Cyber: Show Language Server Output" opens the output channel of the server.

The language status item (`{}` in the status bar) shows the name and the version of the server that is running.

## Testing

The tests run the extension in a real VS Code, which is downloaded on first use, against a built server.
They open a workspace, edit a document and check diagnostics, hover, go to definition, references, rename,
outline, folding, completion, signature help, formatting, type definitions, implementations, selection ranges,
links, a module written by another program and the commands of the extension through the editor's own commands.

```bash
npm install
```

```bash
npm test -- ../../zig-out/bin/cyber-lsp
```

On Linux without a display, run it under `xvfb-run -a`.

## Other editors

`cyber-lsp` speaks the Language Server Protocol over stdin and stdout, so any client can start it.
For Neovim use [cyber.nvim](https://github.com/soomtong/cyber.nvim). Without the plugin (Neovim 0.11 or later):

```lua
vim.filetype.add { extension = { cy = 'cyber' } }
vim.lsp.config('cyber', { cmd = { 'cyber-lsp' }, filetypes = { 'cyber' } })
vim.lsp.enable('cyber')
```
