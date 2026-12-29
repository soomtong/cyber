# cli

Puts a Cyber REPL, or a VM with the modules of the CLI, inside a script. It does not parse command line arguments:
use `os.args()` and `os.parse_args` of [os](os.md) for that.

```cy
use cli
use cy
use test

vm := cli.new_vm()
res := vm.eval('eval', 'x := 1 + 2', {persist_main: true})
test.eq(cy.Success, res.code)
res = vm.eval('eval', 'x', {persist_main: true})
test.eq('`int` 3', str(vm.value_desc(res.val_t, res.value)))
```

## API

| Name | What it does |
| --- | --- |
| `repl()` | Runs a REPL on the terminal, in a new VM. |
| `new_vm()` | A `cy.VM` that imports what a script run by `cyber` imports, `os` and files included. |
| `repl_read_line(prefix)` | Reads a line with a prompt. |
| `repl_doc(query)` | Prints what `cyber doc <query>` prints. An error goes to stderr and the script goes on. |

`cyber doc --api cli` prints every signature. See [REPL commands](../docs.md#repl-commands) and
[Runtime execution](../docs.md#runtime-execution).

## Gotchas

`new_vm()` is not a sandbox. Code that it evaluates can read and write files, run programs and call C, with the rights
of your script. Never pass it text from an untrusted source. `cy.VM()` cannot import `os`, but it can import `c`, so
it is not a sandbox either.

```cy
use cli
use cy
use test

test.eq(cy.Success, cli.new_vm().eval('use os\n_ = os.cwd()!').code)
test.eq(cy.ErrorCompile, cy.VM().eval('use os').code)
test.eq(cy.Success, cy.VM().eval('use c').code)
```

A name that one `eval` declares is gone at the next one unless the config has `persist_main: true`.

```cy
use cli
use cy
use test

vm := cli.new_vm()
test.eq(cy.Success, vm.eval('eval', 'y := 1', {}).code)
test.eq(cy.ErrorCompile, vm.eval('eval', 'y', {}).code)
```

The session does not see the names of your script. It is another VM with its own values and globals.

`eval` does not throw. Check `res.code`, and read `vm.compile_error_summary()` or `vm.panic_summary()`.

```cy
use cli
use cy
use test

vm := cli.new_vm()
res := vm.eval("panic('boom')")
test.eq(cy.ErrorPanic, res.code)
test.assert(vm.panic_summary().contains('boom'))
```

`os.exit` in evaluated code ends the whole program, not only the session.

In a session that `cli.repl()` starts from a script, the command `.doc` prints the manual as in the REPL of `cyber`.
A program that embeds the library has no manual: there `.doc` prints 'The manual is not available here.'.

Only the `cyber` program has this module. A VM of `cy.VM()` cannot import it.

## Real programs

No program in [examples](../../examples) uses `cli` yet.

## See also

[os](os.md) for arguments, input and processes.
