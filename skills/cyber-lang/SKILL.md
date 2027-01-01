---
name: cyber-lang
description: Write, run, check and fix Cyber (.cy) scripts with the `cyber` CLI. Use when a task touches .cy files, asks for a Cyber script, replaces a Python, Perl or shell script with Cyber, or needs a Cyber compile error or panic explained.
---

# Cyber

This copy is built from the source of Cyber. The `references/` files of the table at the end are only in the tree that `cyber doc --skill <dir>` writes: install Cyber, then run it with your skills directory (for example `.claude/skills`) to get the skill of your version. A `cyber` up to 0.5.14 has no `--skill` and no `cyber check`: read `cyber doc --for-agents` instead, and check a script by running it. The compiler and its built-in manual win over this file.

Without `cyber`, install it first:

```bash
curl -fsSL https://raw.githubusercontent.com/soomtong/cyber/master/install.sh | bash
```

Cyber looks like Python: blocks are made by indentation, statements end at a newline, and `for`, `while`, `if`, `fn`, `use` and `print` feel almost the same. But Cyber is statically typed, has value ownership, and has no exceptions. Do not guess an unfamiliar construct from Python. Check "Write this, not that" and the differences from Python first, then the manual.

This text is built into the `cyber` executable and matches the version that prints or exports it (`cyber version`). Older Cyber syntax in your training data (`my`, `dyn`, `func`, `throw`, `catch`, `'$(x)'`, `#[generator] fn f()`, the symbol literal `@name`) is wrong. Write `generator fn f()` and `symbol.name`. If the guide and the compiler disagree, the compiler is right.

When Cyber runs inside another program (an embedding host), the host can load fewer modules, add its own modules, and run code without the `cyber` command. If the host's instructions differ from this guide about running code or about modules, follow the host.

## Running and checking code

While you write:

- `cyber main.cy` compiles and runs a program. A compile error is reported before anything runs, with the file, line and column.
- When you are not sure that a construct or a method exists, run a small file first. There is no `cyber -e 'code'` as in `python -c`: write the file.
- `cyber doc <id>` prints a section of the manual, and `cyber doc --list` lists the ids. `cyber doc --api <module>` prints the functions and types of a module.
- For tests, write a file named `*_test.cy` with `use test`: functions `fn adds() -> !void:` that call `test.eq(expected, actual)`, given to `test.run({test.it('adds', adds)})`. `cyber test` runs every such file, each case on a thread of its own, and exits with 1 when a case failed; `cyber test -filter adds` runs some. `case` is a keyword, so the function is `test.it`. A case that uses a `global` holding a list or a text needs `test.on_main`.

Before you finish:

- `cyber check path...` compiles files (a directory: every `.cy` file below it) without running the program and prints the compile errors. The exit code is 0 when they compile. Compile-time code (`const` initializers, `#{...}`) still runs.
- `cyber fmt path...` rewrites files in one fixed style. `cyber fmt --check path...` writes nothing and exits with 1 when a file would change.
- Run the program or its tests once more and check the exit code.

## Principles

- Write simple code where the types are visible. int, float, bool, str, []T, Map, ?T, !T and types with plain fields are enough.
- Use heap references `^T`, borrows `&T`, `move`, traits, templates, generators, fibers and `spawn` only when you must.
- A call that returns `!T` needs `!` before you print or use the value: `print(f()!)`, not `print(f())`.
- Declare every new variable with `:=` the first time, also inside loops and `if` blocks. `x = ...` only changes a variable that already exists.
- Call only the common methods listed under "Methods that exist" (in the skill: `references/methods.md`), or ones you have checked with `cyber doc --api`. Method names are snake_case.
- Most compile errors say how to fix the code. Do what the message says.

## Write this, not that

Habits from Python, Rust, JavaScript and older Cyber, each with the Cyber form. A quoted error is the first line you get for the habit when that line does not say the fix.

- `def f(a, b):` becomes `fn f(a, b int) -> int:`. Parameter types and the return type are required.
- `class P:` becomes `type P:` with a field per line such as `name str`. A method is `fn (&P) m():`.
- `import os`, `from os import path` become `use os`. For a file: `use g 'geo.cy'`.
- `x = 1` for a new variable becomes `x := 1`. `x = 2` only changes a variable that exists.
- `if __name__ == '__main__': main()` becomes top-level statements, or `fn main():` alone, which runs without a call ('A program with a `main` function cannot have statements or local variables at the top level. Move this into `main`.'). A failure of `main` is written `fn main() -> !void:`.
- `let mut x = 1`, `var x = 1`, `my x = 1` become `x := 1`, or `var x int = 1` for a type.
- `elif c:` and `else if c:` become `else c:`.
- `for x in xs:`, `for i, x in enumerate(xs):`, `for i in range(n):` become `for xs |x|:`, `for xs |i, x|:`, `for 0..n |i|:`.
- `f"{x}"` and `'$(x)'` become `'%{x}'` (`f"{x}"` in a call: 'Expected `)`.'; `'$(x)'` is no error and prints `$(x)`).
- `a if c else b` and `c ? a : b` become `if (c) a else b` (`a if c else b`: 'Expected the end of the line or file, found ...'; `c ? a : b`: 'Expected `else`.').
- `x in xs` becomes `xs.contains(x)` (in a call: 'Expected `)`.').
- `f(a=1)` and `f(a: 1)` become `f(1)`. Optional settings go in a struct whose fields have default values, passed as a literal: `http.get(url, {timeout: time.seconds(10)})`.
- `len(xs)` becomes `xs.len()` ('Undeclared variable `len`.').
- `[1, 2, 3]` becomes `{1, 2, 3}`, and an empty list `[]int{}`. `{'a': 1}` becomes `Map[str, int]{a: 1}`.
- `print(a, b)` becomes `print('%{a} %{b}')` ('Expected `1` arguments, found `2`, when calling the function `fn print(...)`').
- `True`, `False`, `None` become `true`, `false`, `none` ('Undeclared variable `True`.').
- `a && b`, `a || b` become `a and b`, `a or b` ('Cannot find the symbol `&&` for `bool`.'). `&&` and `||` are bitwise.
- `try:` with `except E:` becomes `try:` with `else |e|:`, around calls that end in `!` ('Expected an `else` block after the `try` block.').
- `raise E()` and `throw error.X` become `return error.Name` in a function that returns `!T`.
- Rust's `f()?` becomes `f()!` ('Expected `else`.').
- `match x:` becomes `switch x:` with `case 'A': ...` lines and `else: ...`.
- `lambda x: x + 1` becomes `fn(x int) -> int => x + 1`, or `|x| x + 1` where the type is known ('Expected the end of the line or file, found ...').
- `# comment` becomes `-- comment`. `x := 1; y := 2` becomes one statement per line ('Expected the end of the line or file, found ...').
- `func f():` becomes `fn f():`. `#[generator] fn f()` becomes `generator fn f()`, and `@name` becomes `symbol.name`.

The Cyber forms together:

~~~cy
use test

type P:
    name str
    age int

fn grade(n int) -> str:
    if n >= 90:
        return 'A'
    else n >= 80:
        return 'B'
    else:
        return 'C'

fn half(n int) -> !int:
    if n % 2 != 0:
        return error.Odd
    return n / 2

xs := {3, 1, 2}
total := 0
for xs |i, x|:
    total += i * x
for 0..3 |i|:
    total += i
test.eq(8, total)

m := Map[str, int]{a: 1}
test.eq(true, xs.contains(2) and m.contains('a'))
test.eq(3, xs.len())
p := P{name: 'Ann', age: 3}
label := if (p.age > 2) 'old' else 'young'
test.eq('Ann old B', '%{p.name} %{label} %{grade(85)}')

inc := fn(x int) -> int => x + 1
test.eq(2, inc(1))
var found ?int = none
test.eq(true, found == none)

try:
    test.eq(2, half(4)!)
    _ = half(3)!
else |e|:
    test.eq(error.Odd, e)

switch grade(95):
    case 'A': print('top')
    else: print('other')
~~~

## Where to read next

| Topic | Read |
| --- | --- |
| Python habits that differ, features Cyber does not have | `references/python.md` |
| Methods of `str`, `[]T` and `Map`, sorting | `references/methods.md` |
| Modules: files and processes (`os`), `json`, `csv`, `http`, `regex`, `time` ... | `references/modules.md`, then `cyber doc --api <module>` |
| `?T`, `!T`, `try`, references and borrows | `references/ownership.md` |
| A compile error or panic whose message does not say the fix | `references/errors.md` |
| Whole programs for common tasks: files, arguments, other programs, JSON, CSV, logs, HTTP, threads | `references/recipes.md`, then `references/examples.md` for the language |
| Any other topic of the language | `references/topics.md` (the section ids of the manual), then `cyber doc <id>` |
