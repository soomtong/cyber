# Writing Cyber (guide for coding agents)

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

## Same as Python

- Indented blocks, the colon, `pass`, `break`, `continue`, `return`
- `and`, `or`, `not` with the same precedence as Python: `not a and b` is `(not a) and b`, and `not a == b` is `not (a == b)`
- `==`, `!=`, `<`, `<=`, `>`, `>=` for numbers and strings (strings compare by bytes), `+=`, `-=`, `*=`, `/=`
- Function calls `f(x)`, method calls `s.upper()`, indexing `xs[0]`, the idea of slicing `s[1..3]`
- Single and double quotes are the same for strings. Strings are immutable UTF-8.
- `[]T`, which you use like a list, shares its buffer on assignment (the same aliasing as a Python list)
- `max(a, b)` and `min(a, b)` for two values of the same type

## Differences from Python

Syntax that "Write this, not that" does not cover. A line that starts with Python code gives the Cyber form after it.

- Declaring the same name with `:=` again in the same block is an error.
- Parameters of the same type are grouped: `fn f(a, b int, s str) -> int:`.
- In `for xs |x|:`, `x` is a copy: `x.field = v` is a compile error. To change the elements in place write `for xs |&&x|: x.field = v` (`x.* += 1` for numbers). There `xs` must be a variable or a field path, not a call or a global.
- While a `for` loop runs over a list of strings, lists or objects, replacing one of its elements through another name that shares the buffer (`ys := xs`, a global, a parameter) panics: 'Cannot change `ys[0]` while a call or a loop up the stack borrows `xs`, ...'. Collect the changes and apply them after the loop.
- `for x in ['a', 'b']:` becomes `for {'a', 'b'} |x|:`.
- `for 0..n |i|:` excludes the end. `0..=n` includes the end. `n..>0` counts down.
- Interpolation takes expressions: `'%{a + b}'`.
- The parentheses around the condition of `if (c) x else y` are required.
- `a // b` becomes `a / b`. Integer division truncates toward zero. `//` is an error. Power `**` is the same.
- A function is declared only at the top level, not inside `if`, `for` or another function.
- A method `fn (&P) m():` uses `self` inside. A method that changes the value is `fn (&&P) m():`. A `&P` method can write a number or bool field, but not a `str`, list or Map field: 'Cannot replace a managed value through a shared borrow.' or 'Cannot borrow exclusively through a shared borrow.' means that the method needs `&&P`.
- `P(name='a', n=1)` becomes `P{name: 'a', n: 1}`. A field is set with `:`, not `=`.
- `print` takes exactly one argument. Join values with interpolation.
- `xs.len()` is a method call. `xs.len` without the parentheses is an error.
- `xs.append(1)` stays `xs.append(1)` (or `xs += 1`). It changes `xs` in place and returns nothing.
- For a Map, `k in m` becomes `m.contains(k)`.
- In `{1, 2, 3}`, the list takes the type of its first element (`[]int`), and every other element must have that type. An empty list needs the type: `[]int{}`. You can always write the type: `[]str{'a', 'b'}`.
- In `Map[str, int]{a: 1, b: 2}`, a bare name is a string key. Put an expression key in parentheses: `Map[str, int]{(k): 1}`. An empty Map is `Map[str, int]{}`.
- The tuple `(1, 2)` becomes a named tuple `type Pt(x, y float)`, or a struct.
- `none` is a value only of a `?T` type.
- `assert` becomes `use test`, then `test.eq(expected, actual)`.

Semantics:

- Typing is static. A type error appears as a CompileError before a single line runs. A variable cannot change its type.
- There is no truthiness. The `x` in `if x:` must be a bool. Write `if xs.len() > 0:`. Bitwise operators are `&&`, `||` and `~`. Logic is `and`, `or` and `not`.
- Integers and floats are separate types. An arithmetic operator or a comparison with an int and a float converts the int, on either side, and gives a float: `i * f` is `f * i`. Two ints stay ints: `i / 2` is integer division, so write `i / 2.0` for a float. Only an expression made of literals alone follows the expected type: `var x float = 7 / 2` is 3.5, but `var x float = 7 / 2 + i / 2` divides integers. An integer literal expression takes the type of a narrower integer beside it on either side and must fit: `2 * 8 + b` is a `byte`, `100 * 3 + b` and `b + -2` are errors. A float does not convert back: `i += f` and `var n int = i * f` are errors. Write `int(i * f)`. A float always prints with a fraction: `5.0`, not `5`. Convert with `int(f)` to print `5`.
- A function cannot read a local variable of the outer scope. Pass it as a parameter, or declare a global with `global g int = 0`.
- Using a call that returns a value as a statement is an error. To discard the value, write `_ = f()`.
- A call that returns nothing has no value to name. `xs.sort()` sorts in place: write it as a statement. `ys := xs.sort()` is an error.
- A function that returns a value must return on every path. Otherwise: 'A path through this function ends without a `return`. Return a value on every path.'
- There are no default parameter values and no keyword arguments. Use overloading. For optional settings, take a struct whose fields have default values and pass a literal: `http.get(url, {timeout: time.seconds(10)})`.
- `return` is not allowed at top level.
- A list literal without a type takes the type of its first element, and the other elements must have that type: `{1, 'a'}` and `{1.5, 2}` are errors. Write the type: `[]float{1.5, 2}`.
- A one-character string `'s'` becomes a code point (115) where an integer is expected, without an error: `[]int{1, 'a'}` is `{1, 97}`. If you doubt a variable's type, check it with `var n int = ...`. Among overloads, one that takes a string wins: `bool('1')` calls `bool(str)` and is `false`.
- String indexing and `len()` count bytes. Use `s.count()` for the number of characters.
- `s += t` on a `str` copies the whole string each time, which is slow in a loop over many lines. Collect the pieces in a `[]str` and write `parts.join('')` once.
- A backslash in a string must be one of `\n`, `\t`, `\r`, `\0`, `\\`, `\'`, `\"` or `\xHH`. Any other (`\|`, `\d`, `\.` in a grep or regex pattern) is a compile error. Write the backslash twice: `'a\\|b'`.
- Map iteration follows hash order, not insertion order. If you need an order, copy the keys or entries into a list and sort it.
- A negative index `xs[-1]` panics. Use `xs.last()` or `xs[xs.len() - 1]` for the last element.
- A slice can omit its start or end: `s[..3]`, `s[2..]`. `s[1..3]` excludes the end and `s[1..=3]` includes it. Negative bounds are not allowed. Python's `s[:-1]` is `s[..s.len() - 1]` (`s[..-1]` panics).
- `xs[5]` out of range panics, and `m[k]` on a missing key panics. `m.get(k)` returns `?V`.
- Signed integer overflow (`int`, `i32`, `i16`, `i8`) panics with 'Integer overflow.', and a constant that overflows is a compile error. Use `checked_add` (returns `none`), or `wrapping_add` where you want wrapping. Division by zero panics, and `a.checked_div(b)` / `a.checked_rem(b)` return `none` instead (`checked_div` also for `int.min / -1`).
- A number can contain the digit separator `_`: `1_000_000`, `0xff_ff`.
- `fiber`, `suspend`, `scope`, `spawn`, `sink`, `const`, `begin`, `as`, `enum` and `trait` are reserved words, like `if` or `for`. Do not use them as variable or function names (`spawn` is allowed as a method name, as in `s.spawn`).

## Methods that exist

These are the common methods of the three types you use most. A Python method that is not here may not exist under its Python name. Look for the Cyber name under "Python name to Cyber name". Method names are snake_case: `starts_with`, not `startsWith`.

str (strings do not change; every method returns a new value):

- `s.len()` bytes, `s.count()` characters
- `s.contains(sub)`, `s.starts_with(p)`, `s.ends_with(p)`, `s.index(sub)` and `s.last_index(sub)` give `?int`
- `s.split(sep)` gives `[]str`. `s.split()` without an argument splits at whitespace and drops the empty parts, as in Python.
- `s.replace(old, new)`, `s.upper()`, `s.lower()`, `s.repeat(n)`, `s.concat(t)`
- `s.trim()` cuts spaces, tabs and newlines at both ends. `s.trim({'-', '_'})` cuts the given characters.
- `s.trim_left()` and `s.trim_right()` cut only the start or only the end, by the same rule.
- `s.last()` the last byte
- `s.lines()` gives `[]str` split at `\n` or `\r\n`, without the line breaks and without an empty last line
- `s.pad_left(n)` and `s.pad_right(n)` add spaces until `s` has `n` characters. `s.pad_left(n, '0')` adds `'0'`.

[]T:

- `xs.len()`, `xs.contains(x)`, `xs.index(x)` gives `?int`, `xs.first()` and `xs.last()` (panic when empty)
- `xs.get(i)` gives `?T`, `none` when `i` is out of range: `args.get(1) ?else 'default'`. `xs.count(|x| x > 2)` counts the elements that match. `xs.any(|x| x > 2)`, `xs.all(|x| x > 2)` and `xs.index_by(|x| x > 2)` (gives `?int`) stop at the first element that decides; use them instead of `count(...) > 0`.
- `xs.join(sep)` for `[]str`, gives `str`
- `xs.append(x)`, `xs.insert(i, x)`, `xs.remove(i)`, `xs.clear()`, `xs.pop()` gives `?T`: each changes `xs` in place. `xs = xs.remove(0)` is a compile error
- `xs.appended(x)`, `xs.inserted(i, x)`, `xs.removed(i)`, `xs + x`: each gives a new list and leaves `xs` as it was
- The in-place methods also work on a global list (`global log []str = {}`, then `log.append(s)` in a function). An argument reads the global as it was before the call: `g.append(g.len())` works
- `xs.reverse()` reverses in place and returns nothing, like `xs.sort()`
- `xs.sort()` sorts in place in ascending order (numbers and strings). `xs.sort(|a, b| ...)` sorts by a function that returns true when `a` goes first. Both return nothing.

Map[K, V]:

- `m[k]` (panics when missing), `m.get(k)` gives `?V`, `m[k] = v`, `m.set(k, v)`
- `m.contains(k)`, `m.size()`, `m.keys()` gives `[]K`, `m.values()` gives `[]V` in the same order, `m.remove(k)`, `m.clear()`
- `for m |e|:` gives entries with `e.key` and `e.value`

Python name to Cyber name:

- `sep.join(xs)` is `xs.join(sep)` (the list joins, not the separator)
- `xs.find(x)` is `xs.index(x)`, which gives `?int`: `xs.index(x) ?else -1`
- `xs.pop()` is `xs.pop()`, but it gives `?T`: `v := xs.pop().?` when `xs` is not empty
- `s.startswith(p)` and `s.endswith(p)` are `s.starts_with(p)` and `s.ends_with(p)`
- `s.strip()` is `s.trim()`, `s.lstrip()` is `s.trim_left()` and `s.rstrip()` is `s.trim_right()`
- `s.find(sub)` is `s.index(sub)` and `s.rfind(sub)` is `s.last_index(sub)`. Both give `?int`. For the last part of a path use `path.base(p)`
- `os.path.join(a, b)` is `path.join(a, b)`, `os.path.basename(p)` is `path.base(p)`, `os.path.dirname(p)` is `path.dir(p)`, and `os.path.splitext(p)` is `path.stem(p)` with `path.ext(p)`. Add `use path`
- `len(m)` is `m.size()`. `m.items()` is `for m |e|:`. `list(m)` is `m.keys()`. `list(m.values())` is `m.values()`
- `s.splitlines()` is `s.lines()`. `s.rjust(n)` is `s.pad_left(n)`, `s.ljust(n)` is `s.pad_right(n)` and `s.zfill(n)` is `s.pad_left(n, '0')`
- `reversed(xs)` is `ys := []int{} + xs` then `ys.reverse()`. `ys := xs` shares the elements, and `ys.reverse()` or `ys.sort()` changes `xs` too
- `sorted(xs)` is `xs.sort()`, which changes `xs`. `sorted(xs, reverse=True)` is `xs.sort(|a, b| a > b)`

## Sorting

`xs.sort()` is ascending. For any other order give a function: `|a, b| a > b` for descending, `|a, b| a.n > b.n` for a field.

To sort by a value in a Map, the function must reach the Map. A lambda can use an outer variable only when it is declared with `^` (a heap reference) or is a borrow `&T`. Borrow the Map and use the borrow in the lambda:

~~~cy
counts := Map[str, int]{}
for {'b', 'a', 'b'} |w|:
    counts.get_or_put(w, 0).* += 1
c := &counts
names := counts.keys()
names.sort(|a, b| c[a] > c[b] or (c[a] == c[b] and a < b))
print(names.join(','))
~~~

When you need more than one value per item, copy the items into a list of structs and sort by a field, as in example 4.

## Missing features

Cyber does not have these: list comprehensions, the `lambda` keyword (a lambda is written `|a, b| a + b` and only where the type is known), generator expressions, decorators, `with`, `try/except`, `raise`, inheritance, `*args`, `**kwargs`, `xs.map`, `xs.filter` (write a `for` loop), `abs`, `sum`, `sorted`, `enumerate`, `zip`, f-strings, the ternary `?:`, semicolons, `i++`.

## Modules

`core` is always loaded. Import the others with `use name`, or import single names with `use { cos, pi } from 'math'`. The modules are:

- `math`, `test`, `io`
- `os`: files, directories, environment, processes, `os.args()`. `os.parse_args({'min', 'dry'})` reads `-min=3` and `-dry`. Its result has `get`, `contains` and `rest` (with the script path first). The call exits with status 2 on an unknown option, and `--` ends the options. `cli` reads lines and runs the REPL. System facts: `os.memory()!` (`total`, `available`), `os.disk_usage(path)!` (`total`, `free`, `available`), `os.load_avg()` (`?LoadAvg`, `none` on Windows), `os.uptime()!`, `os.process_memory()!`, `os.user()` (`name`, `uid`, `gid`).
  Text files: `os.read_file(p)!` returns `str`, `os.write_file(p, s)!`. Bytes: `os.read_file_bytes`, `os.write_file_bytes`.
  Programs: `os.cmd({'git', 'status'}).read()!` returns the stdout as `str`, `.run()!` lets the output through, and `.run_status()!` returns `out`, `err` and `code` without an error for a failed exit. Chain `.pipe(os.cmd({...}))`, `.dir(path)`, `.env(name, value)`, `.stdin(text)`, `.stdin_file(path)`, `.stdout_file(path)`, `.stderr_file(path)` and `.timeout(time.seconds(5))` before it. A command that runs past its limit is stopped with `error.TimedOut`. To read the output while a program runs, write `p := cmd.start()!`, then `for p.lines() |line|: ... else |err|: ...`, and `p.wait()!` or `p.kill()` at the end. The `else` block is required for an iterator that can fail. There is no shell: pass every argument as its own string, and use `pipe` instead of `|`. A failed exit is `error.ExitStatus`, a missing program `error.NotFound`. `os.which('rg')` returns the path of a program in `PATH`, or `none`, to check for it first. For a program that needs a terminal (a REPL, `ssh`, colors), `t := os.cmd({...}).start_pty({cols: 100, rows: 30})!` gives an `os.Pty`: `t.write('cmd\n')!`, `t.read(time.seconds(1))!` (chunks, `''` on timeout, `none` at the end), `t.resize(c, r)!`, `t.wait()!`; the input is echoed and lines end in `\r\n`. `os.load_env_file('.env')!` sets the variables of a `.env` file that are not set yet; read them with `os.get_env(name)`.
- `json`, `toon`: parse and stringify, with a value tree. `json.decode(User, text)!` into a struct; for the body of a request `json.decode(T, text, {strict: true, ignore_unknown: false}, &&diag)` (no number as a `str`, no `2.0` as an int, no key twice, no unknown member; `diag.path` tells where). `json.decode_lines(T, text)` reads JSON Lines; `{comments: true, trailing_commas: true}` reads JSONC settings.
- `csv`: `csv.parse(text)! -> [][]str`, `csv.format(rows)`, `csv.decode(Row, text)! -> []Row` by the header (`{strict: true, ignore_unknown: false}` to refuse loose cells and unknown columns), `csv.encode(rows)`. `csv.parse_rows(text)!` gives each row's `line` and `fields`, for `file:line:` messages. Options `{sep: ';', comment: '#', trim: true, crlf: true, keep_blank: true}`.
- `toml`: `toml.decode(Config, text)!` into a struct (fields with defaults or `?T` may be missing, and `diag.unknown` lists the keys that no field took; `toml.decode(Config, text, {ignore_unknown: false}, &&diag)` refuses them), `toml.parse(text)! -> toml.Table`, `toml.encode(&cfg)!`. Dates: `time.DateTime`, `time.Date`, `toml.LocalDateTime`, `toml.LocalTime`. Comments are not kept when writing.
- `xml`: `doc := xml.parse(text)!` (root element; a DTD with declarations is `error.Dtd`, no entities but the five), `doc.find_all('.//item')`, `doc.find("entry[@id='2']/title").?.text()`, `e.attr('id')`, `e.all_text()`, `xml.reader(text)` for events, `xml.encode(el, {indent: '  '})!`, `xml.decode(T, text)!` into a struct (field = attribute or child element by name, `_text` the element's text, `[]T` the repeated elements). Build with `xml.element(name[, text])`, `set_attr`, `add`.
- `binary`: `binary.read(r32, data, at, .big)`, `binary.write(data[..], at, value, .little)`, `binary.append(&&buf, i16(x), .little)`, cursor `r := binary.Reader(data)` with `r.read(r16, .big)!`, `r.take(n)!`, `r.skip(n)!`. Wrap an unsigned result in `int(...)` before printing or math.
- `numeric`: arrays of numbers in one or two dimensions, as a small numpy, of `float` unless you name another type. `numeric.vector({1, 2})`, `numeric.matrix({{1, 2}, {3, 4}})`, `numeric.zeros(rows, cols)`, `numeric.range(0..n)`. `m[r, c]` is a number and `m[.., c]` is a view that shares it (`copy()` for its own). `a + b`, `a * 2` and `a += 1` go element by element, `m.sum()`, `m.mean({axis: 0})` for each column, also `min`, `max`, `std`, `median`, `quantile(p)`. `v > 1` is a mask: `v[v > 1]`, `(v > 1).both(v < 5)`, `m.filter_rows(m[.., 0] > 1)`. Compare two arrays with `a.equal(b)`, not `==`. From CSV: `numeric.from_rows(rows[1..], {cols: {1, 2}, blank: math.nan})!`. `*` is element by element, `a.matmul(b)` the matrix product. No broadcasting: `m.sub_row(m.mean({axis: 0}))`. By a list of indexes: `v.take({3, 0})`, `m.take_rows(m[.., 0].argsort())`. Whole numbers: `numeric.vector(int, xs)`, `a.to(int)`, `a.to(float)`. Arrays of two types do not mix, and `/` of `int` drops the fraction. The types are `numeric.Vector` and `numeric.Matrix`.
- `cbor`: `cbor.encode(x)! -> []byte`, `cbor.decode(T, data)!`, `cbor.parse(data)! -> cbor.Value`, as in `json` (also `{strict: true, ignore_unknown: false}`). `v[2]` reads an integer key of a map, `[]byte` is bytes, `cbor.tag(1, v)` makes a tag. `cbor.encode(x, {deterministic: true})!` sorts the keys.
- `coap`: `coap.get(url, {timeout: time.seconds(10)})!` and `coap.request('PUT', url, {payload: 'on'.to_bytes()})!` give a `Response` with `status` (205 for 2.05), `payload`, `text()!` and `cbor(T)!` (or `cbor(T, {strict: true, ignore_unknown: false}, &&diag)`, also on a `Request`). `cl := coap.connect(url)!` with `cl.get('/path')!` for more than one request. `coap.serve(net.udp_bind('0.0.0.0', coap.Port)!, handle, {signals: {.interrupt}})!` is a server like `http_server.serve`. `obs := coap.observe(url)!` and `while obs.next()! |res|:` follow a resource; a server sends changes with `news := coap.Notifier.new({'/temp'})`, `{notifier: news}` and `news.changed('/temp')`.
- `redis`: `r := redis.connect('redis://127.0.0.1:6379')!` (RESP3, RESP2 for Redis before 6; `redis://:pw@host/2`, `unix:///path`). `r.get(k)!` gives `?str`, `r.set(k, v)!`, `r.set(k, v, {ttl: time.seconds(30), nx: true})!` gives whether it was set, `r.incr(k)!`, `r.expire(k, d)!`, `r.hgetall(k)!` gives `Map[str, str]`. `r.call({'ZADD', 'z', '1', 'm'})!` sends any command and returns a `redis.Value` (`as_str()`, `as_int()`, `as_map()`, `text()`), where an error of the server is `Value.error`. `r.pipeline(cmds)!` and `r.transaction(cmds)!` take `[][]str`. `r.subscribe({'ch'})!` with `r.next_message()!`. In a server: `pool := redis.pool(url, {size: 20})!` once, and `r := pool.get()!` in each handler (it goes back to the pool at the end of the scope). After a broken connection the next command connects again; the failed one is not resent. `r.blpop({'jobs'}, time.seconds(30))!` gives `?redis.Popped` (`key`, `value`); `r.call(args, timeout)` gives one command its own reply time. `http_server.Request.remote.host` is the client's IP (behind nginx, read `X-Real-IP` only when `remote` is loopback). A server error from a typed function is `error.WrongType`, `error.Reply`, ... with `r.last_error()` for the text.
- `postgres`: `use pg 'postgres'`, `db := pg.connect('postgres://user:pw@host/db')!`, `db.exec(sql, {.str('a'), .int(1)})!` gives the changed rows, `db.query(T, sql, args)! -> []T` reads rows into a struct by column name (`?T` fields take NULL) or a one-column type, `query_one`, `db.last_error().?.code` after `error.Server`. Placeholders are `$1`, `$2`. `db.transaction(fn(tx &&pg.Conn) -> !T: ...)!` commits or rolls back on error. `p := pg.pool(url, {size: 10})!` and `c := p.get()!` lend a `Conn` to a fiber until `c` goes out of scope (`error.Exhausted` after `wait`). `Config.statement_timeout`, `pg.cancel(db.cancel_key())`. TLS by `sslmode` (`prefer` by default, `verify-full&sslrootcert=ca.pem` over an untrusted network).
- `mysql`: `use mysql`, `db := mysql.connect('mysql://user:pw@host/db')!`, the API of `postgres` with `?` placeholders: `db.exec(sql, {.str('a'), .int(1)})!`, `db.query(T, sql, args)!`, `query_one`, `db.last_insert_id()`, `db.last_error().?.number` (1062 duplicate key) after `error.Server`. Values read as MySQL's text (`DATETIME` as `str`, `BOOLEAN` as `bool`). `db.transaction(fn(tx &&mysql.Conn) -> !T: ...)!`, `mysql.pool(url, {size: 10})!` with `p.get()!`, `mysql.cancel(db.cancel_key())` (`KILL QUERY`). TLS by `ssl-mode` (`PREFERRED` by default, `VERIFY_IDENTITY&ssl-ca=ca.pem` over an untrusted network); `?socket=/path` for a Unix socket.
- `sqlite`: `use sqlite`, `db := sqlite.open('app.db')!` (`':memory:'` too), built in, the API of `postgres` with `?` or `$1` placeholders: `db.exec(sql, {.str('a'), .int(1)})!`, `db.query(T, sql, args)!`, `query_one`, `db.last_insert_id()`, `db.transaction(...)`, `sqlite.pool(path)!`. A column converts only from its own type (text is not an `int`). `error.Server` with `db.last_error().?.code` (2067 duplicate key), `error.Busy` for a lock past `busy_timeout` (5 s). Calls block the thread. For a server open with `sqlite.open(path, {wal: true})!` (WAL, readers do not wait; needed by Litestream).
- `pool`: the bookkeeping behind the `redis`, `postgres`, `mysql` and `sqlite` pools, for a module that lends connections of its own: `core := ^pool.Core[^Wire]{opts: {size: 10}}`, `pool.get(core)!` (an idle one, or `none` with a `pool.Slot[^Wire]{core: core}` to make one), `pool.give_back(core, w, born, clean)`; `T` needs `drop_connection()`.
- `tls`: `s := tls.client(host, {})!` is a TLS client over bytes: loop `step := s.handshake(got)!`, send `step.out` until `step.done`; then `s.encrypt(data)!` and `s.decrypt(bytes)!.data` (loop until data comes: TLS 1.3 tickets decrypt to nothing), `s.close()!` before closing the socket. Most code uses it through `postgres`.
- `archive`: `archive.create('b.tar.gz', {'dir'})!`, `archive.extract('b.zip', 'out')!` (refuses `..` and outside links with `error.UnsafePath`, 4 GiB limit), `archive.open(src)!` then `while r.next()! |e|: r.read()!`, `archive.writer(dest)!` with `add_path` · `add_bytes` · `finish()!`.
- `compress`: `compress.gzip(data) -> []byte`, `compress.gunzip(bytes)!`, `compress.unpack(bytes)!` (gzip, zlib, zstd or xz by the first bytes), `compress.pack(.zlib, bytes, 9)`. Text of the result: `str(bytes)`.
- `regex`: a regular expression engine without backtracking (linear time).
- `peg`: parsing expression grammars.
- `time`: clocks, durations, dates and IANA time zones. `for time.every(time.minutes(1)) |n|:` runs a body every minute on a fixed schedule (missed ticks are dropped; `n` numbers the tick).
- `random`: `random.int(1..=6)` (the range decides the bounds), `random.float()`, `random.choice(xs)` gives `?T`, `random.sample(xs, k)`, `random.weighted(weights)` gives an index, `random.shuffle(&&xs)`, `random.seed(42)` for a run that repeats. For secrets: `random.secure_int(r)`, `random.token_hex(16)`, `random.uuid4()`. `random.uuid7()` sorts by time (database keys), `random.uuid5(random.ns_dns, name)` is the same for the same name.
- `diff`: `diff.unified(old, new, {from: 'a/f', to: 'b/f'})` is a `diff -u` patch (`''` when equal); `diff.apply(old, patch)!` applies one (no fuzz, `error.Mismatch`); `diff.lines(a, b)` / `diff.items(xs, ys)` give `Edit`s (`op` `.equal`/`.delete`/`.insert`, `a_start..a_end`, `b_start..b_end`).
- `log`: `log.info('served', 'path', p, 'ms', 12)` writes `INFO  served path=/x ms=12` to stderr; up to 6 key-value pairs after the message (keys `str`, values any type). Levels `debug`/`info`/`warn`/`error`, default `info`. `log.setup({level: .debug, format: .json, file: 'app.log'})!`; no env var is read, use `log.parse_level(os.get_env('LOG_LEVEL') ?else 'info')`. `log.with('request_id', id)` gives a `Logger` with the same methods.
- `semver`: `semver.satisfies(version_text, '>=18')!` checks a tool's version against an npm range (`^1.2`, `~1.2.3`, `1.x`, `>=1 <2`, `||`). `semver.parse(s)!` needs all three numbers; versions compare with `<` and `==` (build metadata ignored). `semver.max_satisfying(tags[..], '^1.2')!` picks a release.
- `retry`: `retry.run(retry.exponential(time.millis(100)).times(5), |_| http.get(url))!` calls again after an error and waits as the policy says. When the policy gives up, the call returns the last error. Policies: `spaced`, `exponential`, `fixed`, with `times`, `up_to`, `cap`.
- `encoding`: `encoding.base64_encode(x)`, `base64_decode(t)!` (bytes), `hex_encode` · `hex_decode`; `{url: true, pad: false}` for URL-safe base64. `encoding.escape_html(s)` before putting user text into HTML.
- `hash`: `hash.sha256(x).hex()`, `hash.file(.sha256, path)!`, `hash.Hasher(.blake3)` with `update` and `finish`, `hash.hmac(.sha256, key, msg).matches(hex)`, `hash.pbkdf2(.sha256, pw, salt, rounds, 32)`.
- `crypto`: `key := crypto.new_key()`, `crypto.seal(key, plain)` and `crypto.open(key, sealed)!` (`error.Auth` when changed), `crypto.password_hash(pw)` and `crypto.password_verify(stored, pw)!`, `crypto.generate(.ed25519)` with `pair.sign(msg)` and `crypto.verify(.ed25519, pair.public, msg, sig)`, `crypto.hkdf(.sha256, ikm, salt, info, 32)`, `crypto.password_key(pw, salt)` for a `seal` key from a password (keep the 16-byte salt), `crypto.needs_rehash(stored, opts)!` after raising costs. Store passwords with `password_hash`, not `hash.pbkdf2` or a plain digest.
- `url`: `url.parse(text)!` gives a `url.Url` (`scheme`, `host` (`?str`), `port` (`?int`), `path`, `query` (`?str`)), `u.join(href)!`, `u.params()!.get('q')`, `url.Query` (`add`, `text()`), `url.encode_component(s)`.
- `term`: `term.red(s)`, `green`, `yellow`, `bold`, `term.style(s, {fg: .cyan, bold: true})` (plain when the output is not a terminal, or with `NO_COLOR`), `term.width()`. `term.display_width(s)` counts terminal columns (Hangul, CJK and emoji take 2), for padding table cells instead of `s.count()`. `term.table(rows, {align: {.left, .right}})` lines up rows (returns text), `term.wrap(s, width)` and `term.truncate(s, width)` fit text and keep styles, `term.progress(total, label)` draws a bar on stderr only at a terminal. `term.select(prompt, items)! -> ?int` (arrow-key menu on stderr, numbered line on a pipe), `term.confirm(prompt)! -> bool`, `keys := term.raw()!` then `while keys.read()! |k|: switch k.name(): case 'up', 'ctrl+c', 'q': ...` for keys one at a time (terminal restored on exit, panic and Ctrl-C).
- `path`: path strings with `/`: `path.join(a, b)`, `path.base(p)`, `path.dir(p)`, `path.ext(p)` (`'.txt'`), `path.stem(p)`, `path.normalize(p)`, `path.is_absolute(p)`, `path.relative(base, target)` (`?str`). It does not touch the file system.
- `glob`: `glob.glob('src/**/*.{cy,zig}')` lists the files that fit, sorted; `glob.match(pattern, p)` tests a path string. `*` skips names that start with `.`.
- Signals: `trap := os.trap({.interrupt, .terminate})`, then `if trap.try_wait() |sig|: break` in a loop, or `trap.wait(time.seconds(1))` as a sleep that wakes for a signal. Without a `Trap`, Ctrl-C ends the script at once and no `@deinit` runs. With one, leave the loop normally so that each `@deinit` runs. `os.pid()`, `os.send_signal(pid, .terminate)`.
- Futures: `time.await_timeout(spawn f(), time.seconds(5)) !else |err| ...` waits with a limit. Past the limit the error is `error.TimedOut`, and the thread runs on until the program ends. For an `f` that returns `E!T` the result is `(TimeoutError || E)!T`, and one `!` unwraps both. `Future.await_all(futs)` returns the results in order. `Future.wait_any(futs)` returns the index of the first that is done.
- There is no `async`: a call that waits (`conn.read`, `http.get`, `os.cmd(...).run()`) is written the same everywhere. Inside a fiber of `scope |s|:` it suspends only that fiber, so one `s.start(f, {args})` per task runs many waits on one thread. `spawn` is for CPU work.
- Sending: `spawn` copies its arguments and its result into the other thread's heap: values, `str`, slices, `Array`, `Map`, vectors `[N]T` and `[..N]T`, options, choices, structs and boxes `^T` of those. A box arrives as a new object, so a change on one thread is not seen on the other. A trait object `^Dyn[T]` is sent as a copy of the object behind it; one whose type cannot be sent panics at `spawn`. A closure `Func[...]` is sent with copies of what it captured. A `NoCopy` type or one with `@deinit` needs `fn (&T) @send(dst Thread) -> T`, which sends a field with `dst.send(&self.field)`. A sent value is a copy: return what the thread found instead of changing an argument. Sending costs as much as the value reaches, and `await` copies the result too, so send each thread its share and return a summary. A `^Dyn[T]` or a closure that holds a value that cannot be sent panics at `spawn` (in a result, at `await`), not at compile time.
- Inside `scope |s|:` start CPU work with `fut := s.spawn(f, {args})`, not a bare `spawn`. The block waits for the thread on every way out, even for a dropped future (`_ = s.spawn(...)`). An `E!T` error of `f` fails the block, and `fut.await()` works after the block too. After an error or at a deadline the block cancels the thread where it waits (`await`, `time.sleep`, a nested `scope`). `await` of a cancelled thread's future panics, so take the results inside the block when a cancel can happen. The arguments are sent like `spawn`'s (no `&T`).
- A spawned thread cannot use a global that holds heap values (`str`, `[]T`, `Array`, `Map`, `^T`): it panics 'A spawned thread cannot use the global ...'. Pass the value as an argument of `spawn` and return the result. Number globals are shared.
- `net`: `net.connect_unix(path)` / `net.listen_unix(path)` give the TCP `Conn` / `Listener`. Remove the socket file yourself afterwards. UDP is `sock := net.udp_bind('0.0.0.0', 0)!`, `sock.send_to(data, host, port)!`, `d := sock.recv_from(buf.span())!` (`d.size`, `d.host`, `d.port`). Multicast is `sock.join_group('224.0.1.187', 'en0')!` on a socket bound to `'0.0.0.0'`, and `d.multicast` tells such a datagram.
- `dns`: `dns.mx(name)!` (`Mx{host, pref}` sorted), `dns.txt(name)!` (strings of a record joined), `dns.srv(name)!`, `dns.cname(name)!` (`?str`), `dns.ns`, `dns.reverse(ip)!`, `dns.query(name, .soa)!` (`Record{name, kind, ttl, value}`); `{servers: {'1.1.1.1'}, timeout: time.seconds(2)}` as the last argument. A missing name is `error.HostNotFound`, no records is an empty list. For the address of a host use `net.resolve`.
- `websocket`: `ws := websocket.connect('wss://host/path', {headers: {...}, protocols: {'chat'}})!`, `ws.send('text')!` or `ws.send(bytes)!`, `while ws.recv()! |msg|:` with `msg.kind` (`.text`/`.binary`) and `msg.text()`; `recv` gives `none` when the server closes (`ws.close_code()`), answers pings itself. `ws.close()!` at the end. `ws.set_timeout(time.seconds(5))` bounds `recv`; one fiber uses a connection, so interleave `send` between bounded `recv` calls.
- `http`: `res := http.get(url)!` returns a response for any status (`res.status`, `res.ok()`, `res.text()!`, `res.header(name)`). Its errors are those of the request: a name that does not resolve, a timeout, a bad URL. Options such as `{timeout: time.seconds(10)}`.
  Large downloads: `res := http.download(url, 'file.zip')!` writes a 2xx body straight to the file (`res.size` bytes). `path` must be a regular file or new, and a failure leaves it as it was. Check `res.ok()`: another status leaves the file alone, and its body is in `res.body`.
- `mime`: `mime.from_path(p)` is the `Content-Type` of a file by its extension (`text/html; charset=utf-8`, `application/octet-stream` when unknown).
- `cron`: `s := cron.parse('30 9 * * mon-fri')!` reads five crontab fields or `@daily`; `s.next(dt).?` is the next matching `time.DateTime` after `dt` in its zone (Vixie DST rules), `s.wait(zone)` sleeps until it. No seconds field, no `L`/`#`.
- `http_server`: `http_server.serve(net.listen(host, port)!, handle, {signals: {.interrupt, .terminate}})!` with `fn handle(req &http_server.Request) -> !http_server.Response`. Answer with `http_server.text(s, 404)`, `http_server.json(value)` or `http_server.redirect(url)`. Cookies: `req.cookie('sid')` and `res.set_cookie({name: 'sid', value: v, secure: true})` (never `headers['Set-Cookie']`); forms check `http_server.csrf_verify(token, secret, sid)`. Handlers run as fibers on one thread, so they can share a `^T`, and a panic ends the server. `http_server.serve_parallel` takes the same arguments and runs each handler on a thread: use it for handlers that compute or may panic. A closure works there too, and each request gets a copy of what it captured (a table of routes in a `^Map`), so a change to a capture is lost. Server-sent events: `return http_server.events(fn(w &&http_server.Stream) -> !void => ...)` with `w.event(data)!` / `w.event(http_server.Event{data: d, event: 'tick', id: '1'})!` in a loop until the write fails (client left) or `w.stopping()`; `{stream: f}` streams any body in chunks. A WebSocket server: `return websocket.upgrade(req, chat)` with `fn chat(ws &&websocket.WebSocket) -> !void`.
- `meta`, `cy` (the Cyber parser), `cli` (the REPL and a VM with the modules of the CLI), `c` and `libc` (FFI) are for advanced use.

An embedding host can refuse a module. Then `use name` fails with 'Failed to load the module `name`.', 'Failed to resolve the module `name`.' or a message from the host. Do not retry it. Use what the host provides.

`cyber doc --api <module>` prints the functions and types of a module with their signatures. `cyber doc --std <module>` prints what a module is for, what goes wrong and which examples use it. An embedding host may give them to you in another way. The manual sections `modules` and `ffi` describe how modules and FFI work.

## Errors and Option (instead of exceptions)

- A value that may be absent has type `?T`. To unwrap: `if x |v|:`, `x ?else default`, `x.?` (panics when absent).
- `x?.member` reads a field or calls a method only when `x` is not `none`, and gives an option: `n.checked_mul(3)?.checked_add(1)` is a `?int`. The left side must be a `?T`, and the expression cannot be assigned to.
- `?else` and `!else` take the whole rest of the expression as the default. Put them in parentheses inside a larger expression: `(h() ?else '') == 'server'`, `(f() !else 0) + 1`.
- An operation that may fail returns `!T`. A failure is `return error.Name`. The caller has three ways to handle it: `f()!` passes the failure on, and the enclosing function must return `!U`. `f() !else default` gives a default. A `f() !else |e|:` block handles it, and must end with `return` or `panic`.
- `s.index(x)` gives `?int`. Test it with `if s.index(x) |i|:` (found at `i`) and `else:`, or with `if idx == none:`. `not idx`, `idx >= 0` and `idx!` are errors.
- `!` and `!else` work only on a `!T` value. On a `?T` (such as `s.index(x)`) use `?else`, `.?` or `if x |v|:`.
- To handle several calls together, use a `try:` block with `!` inside and receive the failure in `else |e|:`.
- `panic('msg')` cannot be caught. Use it for program bugs only. Return normal failures as `!T`.
- An error from `f()!` at the top level, or returned by `fn main() -> !T`, is an uncaught error and ends in a panic. To print a failure and go on, wrap the top-level code in a `try:` block and print it in `else |e|:` (a top-level `!else` block cannot end with `return`).
- A call that returns `!T` must be handled, even `!void`. A bare `os.write_file(p, s)` is an error. Write `os.write_file(p, s)!` inside `try:`, or `os.write_file(p, s) !else |e|:`.
- Unwrap a `!T` before you use the value: `x := r()!`, then `x.len()`. `print(r())` and `r().len()` are errors.
- `int('abc')` and `float('abc')` give 0 without an error. When you need validation, use `int.parse(s) !else ...` or `float.parse(s) !else ...`.
- The two rules meet on one letter: with `z := 'Z'`, `int(z)` parses the string and gives 0, but `int('Z')` takes the literal as the code point 90. To get the code of the first byte from a variable, use `int(z[0])`.

## Values, references, borrows

- Struct assignment copies. It is not shared like a Python object. `q := p; q.age = 9` does not change p.
- To share, lift the value to the heap with `^`: `p := ^P{name: 'a', age: 3}`. Read and write fields as `p.age`, and use `p.*` for the whole value.
- An operator on a reference works on the value it points to only through `.*`: `n.* += 2`, `out.* += 'x'` for `out := ^[]str{}`.
- To let a function modify an argument, declare `fn inc(p &int)` and call `inc(&a)`.
- A struct or fixed-size vector `[N]T` is at most 65535 bytes (`[8191]int`, `[65535]byte`). For a large buffer use a slice: `buf := []byte(1 << 20, 0)`.
- `Array[T]` cannot be copied. Passing or assigning a variable moves it (`total(a)`, `b := a`), and using the original after that is an error that names the move, until it is assigned again (`a = step(a)` is allowed, in a loop too). For an ordinary list use `[]T`.
- A closure copies the locals it uses when it is created (`over := fn(x int) -> bool => x > limit`). It does not see a later change of the local, and assigning to a captured local in the lambda is an error.
- To share a variable with a lambda, declare it as `^T` (`count := ^0`) and change it through the reference (`count.* += 1`). The lambda keeps its own copy of the reference, so assigning it (`count = ^5`) or borrowing it (`&count`) in the lambda is an error. The same holds for a captured borrow.
- A lambda cannot copy a `NoCopy` value such as a `Map`. Borrow it before the lambda, or declare it `^T`. A borrow of a global or of a place behind a `^T` (`g := &G`) cannot be captured: borrow inside the lambda.
- In the REPL and in hosts that keep top-level variables between runs, a top-level borrow (`c := &x`) cannot be kept ('Cannot persist local ... of borrow type'). Borrow inside a function, or use `^T`.

## Examples

1. Declarations, interpolation, control flow

~~~cy
total := 0
for 1..=10 |i|:
    if i % 2 == 0:
        total += i
    else i == 7:
        total += 100
print('total=%{total}')
~~~

2. Functions and type conversion

~~~cy
fn mean(xs []int) -> float:
    sum := 0
    for xs |x|:
        sum += x
    return float(sum) / float(xs.len())

print(mean({1, 2, 3, 4}))
~~~

3. Building and sorting a list (append changes the list in place)

~~~cy
names := {'bob', 'alice'}
names += 'carol'
names.append('dave')
names.sort()
print(names.join(','))
~~~

4. Counting with a Map, then sorting the words by count (do not rely on hash order)

~~~cy
type WordCount:
    word str
    n int

counts := Map[str, int]{}
for 'the cat and the hat'.split(' ') |w|:
    counts[w] = (counts.get(w) ?else 0) + 1

rows := []WordCount{}
for counts |e|:
    rows += WordCount{word: e.key, n: e.value}
rows.sort(|a, b| a.n > b.n or (a.n == b.n and a.word < b.word))
for rows |r|:
    print('%{r.word}: %{r.n}')
~~~

5. Struct, methods, copy semantics

~~~cy
type Account:
    name str
    balance int = 0

fn (&&Account) deposit(n int):
    self.balance += n

fn (&Account) summary() -> str:
    return '%{self.name}: %{self.balance}'

a := Account{name: 'kim'}
a.deposit(50)
b := a
b.deposit(1)
print(a.summary())
print(b.summary())
~~~

6. Option

~~~cy
fn first_even(xs []int) -> ?int:
    for xs |x|:
        if x % 2 == 0:
            return x
    return none

if first_even({1, 4, 5}) |v|:
    print('found %{v}')
print(first_even({1, 3}) ?else -1)
~~~

7. Returning and handling an error

~~~cy
fn safe_div(a, b int) -> !int:
    if b == 0:
        return error.DivByZero
    return a / b

fn describe(a, b int) -> str:
    q := safe_div(a, b) !else |e|:
        return 'failed: %{e}'
    return 'ok: %{q}'

print(safe_div(9, 3) !else -1)
print(describe(9, 3))
print(describe(1, 0))
~~~

8. Error propagation and the try block

~~~cy
fn parse_sum(a, b str) -> !int:
    x := int.parse(a)!
    y := int.parse(b)!
    return x + y

try:
    n := parse_sum('4', '5')!
    print(n)
    m := parse_sum('4', 'x')!
    print(m)
else |e|:
    print('bad input: %{e}')
~~~

9. enum and switch (no else needed when every case is covered)

~~~cy
type Level enum:
    case low
    case high

fn label(l Level) -> str:
    switch l:
        case .low: return 'L'
        case .high: return 'H'

print(label(Level.high))
print(Level.high.name())             -- high (the case name)
print(Level.from_name('low') ?else Level.high)

-- A switch expression gives a value; a case may leave instead.
total := 0
for {'a', 'b', 'skip'} |s|:
    n := switch s:
        case 'a' => 1
        case 'b' => 2
        else => continue
    total += n
print(total)
~~~

10. Shared reference and borrow

~~~cy
fn bump(n &int):
    n.* += 1

x := 1
bump(&x)

shared := ^x
alias := shared
alias.* = 10
print('%{x} %{shared.*}')
~~~

11. A test file

~~~cy
use test

fn clamp(x, lo, hi int) -> int:
    return max(lo, min(x, hi))

test.eq(5, clamp(5, 0, 10))
test.eq(0, clamp(-3, 0, 10))
test.eq(10, clamp(42, 0, 10))
~~~

## Errors whose message does not say the fix

Most compile errors say how to fix the code, for example 'Did you mean starts_with?', 'Write else cond:, not else if cond:', 'Unwrap it with ! first'. Follow those. The errors below do not, so the cause and the fix are given here. Each line is the first line of the error.

- 'Expected the end of the line or file, found ...': `lambda x:`, `a if c else b`, a semicolon, two statements on one line. Rewrite in Cyber syntax.
- 'Expected an operand on the right.': `i++`. Write `i += 1`.
- 'Expected `]`.': a list comprehension. Write a `for` loop that appends.
- 'Expected `,`.' in a function declaration: a default parameter value. Remove it and add an overload.
- 'Expected `)`.' in a call: `x in xs`, `f"{x}"`. Write `xs.contains(x)` and `'%{x}'`.
- 'Expected an `else` block after the `try` block.': `except` after `try:`. Write `else |e|:`.
- 'Expected `else`.': Rust's `f()?`, or the ternary `c ? a : b`. Write `f()!`, or `if (c) a else b`.
- 'Expected a target type or at least one element.': an empty `{}`. Write `[]int{}` or `Map[str, int]{}`.
- 'Expected type `bool`, found `int`.': a truthy condition. Use a comparison.
- 'Expected type `int`, found `float`.': a float is stored in an int (`i += f`, `var n int = i * 0.5`). An int and a float in one expression give a float. Convert the result with `int(...)`.
- 'Expected `int`, found `float`.': a float in a bitwise operator (`i && f`, `i << f`). Convert it with `int(f)`.
- 'The variable `x` is already declared in the block.': repeated `:=`. Write `x = ...`.
- 'Undeclared variable `x`.' inside a function: an outer local variable. Pass it as a parameter, or use `global`.
- 'Undeclared variable `abs`.' (also `sum`, `sorted`, `enumerate`, `zip`): a Python builtin that Cyber does not have. Write a loop.
- 'Cannot find the symbol `map` in `[]int`.' (also `filter`): write a loop.
- 'Expected `1` arguments, found `2`, when calling the function `fn print(...)`': write `print('%{a} %{b}')`.
- 'Cannot find the symbol `&&` for `bool`.': logical AND. Write `and`.
- 'Cannot copy ...: the type implements `NoCopy`.': copying a `NoCopy` element out of an `Array` (`x := a[0]`). Borrow it with `&a[0]`, or use `[]T`.
- 'Cannot copy `R`: the type has a `@deinit` and no `@copy`.' (also 'A slice `[]R` copies its elements ...', 'Expected `R` to implement `Copyable`. `R` has a `@deinit` and no `@copy` ...'): a type with `@deinit` is `NoCopy` unless it has a `@copy`. Move it (`move x`), keep it in an `Array[R]` instead of `[]R`, or add `fn (&R) @copy() -> R` when a copy should own its own resource.
- 'The main block cannot return.': a top-level return. Wrap the code in `fn main():`.
- 'A path through this function ends without a `return`. Return a value on every path.': some path has no return. Add a return at the end.
- '`fn` declarations are not allowed here.': a function inside a block. Declare it at the top level.

Runtime panics: 'The index -1 is out of bounds.' is a negative or too large index or slice bound of a list (use `xs.last()` for the last element), 'Out of bounds.' is the same for a `str`, and 'The map does not have this key.' is `m[k]` on a missing key (use `m.get(k)`).

An error raised inside a template can point to a line of a standard module (the module name and line, such as `core:196:5`) instead of your code. Check the call expression yourself.
