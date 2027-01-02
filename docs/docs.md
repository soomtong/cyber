# Table of Contents.
- [Introduction.](#introduction)
- [Syntax.](#syntax)
- [Basic types.](#basic-types)
- [Custom types.](#custom-types)
- [Control flow.](#control-flow)
- [Functions.](#functions)
- [Memory.](#memory)
- [Error handling.](#error-handling)
- [Concurrency.](#concurrency)
- [Metaprogramming.](#metaprogramming)
- [Modules.](#modules)
- [FFI.](#ffi)
- [libcyber.](#libcyber)
- [CLI.](#cli)

<!--TOC-END-->

<!--This does not contain module docs. Use docs.md from releases instead or generate it by using docs/gen-docs.cy -->

# Introduction.

Cyber is a safe, fast, and concurrent programming language.

The areas of focus for the language include:
* Static typing with primitives, references, structs, options, enums, choices, traits, and generic types.
* Memory safety. Favors structured and flat memory use through borrowing and reference counting. (No garbage collector.)
* Value ownership and deinitializers.
* Metaprogramming with templates, inline evaluation, and compiler hooks.
* Concurrency. Threads that run in parallel, futures and `await` to wait for them, fibers and `scope` blocks for structured concurrency, and generators.
* Interpreted by a bytecode virtual machine. A CLI runs scripts, and `libcyber` embeds the VM in a host application.
* Embedding controls that let a host restrict a script: raw pointers, the modules it can load, its memory, its stack and its run time.
* Introspection. Much of the internals such as the builtin types and runtime is written in Cyber and can be inspected from the source code or the [API docs](api.html).

These docs provide a reference manual for the language. It can be read in order or browsed from the navigation. Features that are marked `Planned` have not been completed at the time of writing.

> _Background._ Cyber began as a dynamically typed language with reference counting, fibers and exceptions (0.3). The 0.4 line turned it into a statically typed language with ownership, borrows, results, generators and threads. This fork continues from there with one purpose: a command that runs scripts directly, for the work that Python, Perl and shell scripts do, and a VM that a host can embed. A program is compiled to bytecode and interpreted. There is no native backend today, because quick startup, a small runtime and scripts that a host can stop come first.

## Hello World.
Here is a simple example that offers a sneak peek into the language:
```cy
use random

nouns := []str{'World', '世界', 'दुनिया', 'mundo'}
nouns += random.float().fmt()
for nouns |n|:
    print('Hello, %{n}!')
```

# Syntax.

<table><tr>
<td valign="top">

* [Statements.](#statements)
* [Comments.](#comments)
* [Blocks.](#blocks)
* [Variables.](#variables)
  * [Local variables.](#local-variables)
  * [`var` declaration.](#var-declaration)
  * [Variable scopes.](#variable-scopes)
  * [`global` variables.](#global-variables)
* [Constants.](#constants)
</td><td valign="top">

* [Reserved identifiers.](#reserved-identifiers)
  * [Keywords.](#keywords)
  * [Contextual keywords.](#contextual-keywords)
  * [Literals.](#literals)
* [Operators.](#operators)
  * [Arithmetic operators.](#arithmetic-operators)
  * [Comparison operators.](#comparison-operators)
  * [Logic operators.](#logic-operators)
  * [Bitwise operators.](#bitwise-operators)
  * [Operator overloading.](#operator-overloading)
</td>
</tr></table>

[^top](#table-of-contents)

## Statements.
A statement ends with the new line character:
```cy
a := 123
```

Inside parentheses, brackets, or braces, a line can end after the opening one, a comma, or an operator, and continue on the next line:
```cy
sum := add(1, 2, 3, 4,
    100, 200, 300, 400)

colors := {'red', 'blue', 'green',
    'purple', 'orange', 'yellow'}
```

A statement can wrap to the next line if the last token before the new line is an operator or keyword.
```cy
gameover := health <= 0 or
    player.collides_with(spikes)

if year > 2020 and year <= 2030 and
    month > 0 and month <= 11:
    print('Valid')
```

A line continues the expression of the line before when it is indented deeper than its statement and starts with `.name`. This way a chain of calls can put one call on each line. `.?`, `.*`, `.!name` and `?.name` continue the expression too. Blank lines and comment lines between are skipped:
```cy
policy := retry.exponential(time.millis(100))   -- 100 ms, 200 ms, 400 ms, ...
    .cap(time.seconds(5))
    .times(5)

fn words(text str) -> int:
    return text
        .split(' ')
        .len()
```
The line continues the term right before the line end, as it would on one line: `1 + s\n    .len()` is `1 + s.len()`.

A line that is not indented deeper than the statement is not part of it. At the indentation of a block, or of the cases of a `switch`, it starts a statement or a case of its own. At another indentation it is an error: 'Unexpected indentation. A line that continues a chain with `.name` is indented deeper than the statement it continues.'

In the arguments of a call, a line end also separates two arguments (`add(1\n    2)`), but not before a line that continues a chain: `f(.red\n    .green)` is `f(.red.green)`. Write a comma between two arguments when the second starts with `.`.

## Comments.
A single line comment starts with two hyphens and ends at the end of the line.
```cy
-- This is a comment.

a := 123   -- This is a comment on the same line as a statement.
```
`#`, `//` and `/*` do not start a comment. A `#` followed by a space or the end of the line is a parse error that says to use `--`, and so are `//` and `/*` outside of a string.

## Blocks.
Some statements can start a new block with a colon.
The first statement in a new block must be indented further.
Indentation can be spaces or tabs but not both.
```cy
-- This `if` statement begins a new block.
if true:
    a := 234
```

Subsequent statements in the block must follow the same indentation.
The block ends when a statement recedes from this indentation:
```cy
items := {10, 20, 30}
for items |it|:
    if it == 20:
        print(it)

    -- This is the first statement outside of the `if` block.
    print(it)
```

A block with a single statement can be written in a single line:
```cy
-- A single line block.
if true: print(123)

if true: print(123)
    -- Indentation error. The `if` block already ended.
    print(234)
```

Since blocks require at least one statement, `pass` can be used as a placeholder statement:
```cy
fn foo():
    pass
```

## Variables.
Variables allow values to be stored as named locations in memory.

> _Background._ Types are inferred locally: a variable takes the type of its initializer, and a function signature is always written out. Inference does not run across functions as it does in ML or Haskell, because implicit conversions, overloads and the width of a number literal need the expected type at the place where they are used. Only a declaration introduces a name, so a misspelled name in an assignment is a compile error and not a new variable.

### Local variables.
`:=` declares a variable with the type inferred from the initializer.
```cy
a := 123
```

Variables can be assigned afterwards using the `=` operator:
```cy
a = 234
```

Several variables are declared or assigned at once with commas. Every value on the right is evaluated, from left to right, before the first one is stored, so a swap needs no temporary:
```cy
a, b := 0, 1
for 0..10:
    a, b = b, a + b
print(a)     --> 55

x, y := 'left', 'right'
x, y = y, x
pt.x, pt.y = pt.y, pt.x
xs[0], xs[1] = xs[1], xs[0]
```
Each side has the same number of items. Otherwise the error is '2 places take 2 values, found 3.' A function returns one value, so `q, r := divmod(7, 2)` is an error: the right side has one value.

The places of `=` are variables, fields and elements. The names of `:=` are new variables. Compound assignments (`+=`) take one variable.

A value that cannot be copied (`NoCopy`, such as `Array`) moves, as in a single assignment. A literal takes the type of its place (`i, j = 0, 1` for `i32` variables).

A one-line body can hold a multiple assignment (`if c: a, b = b, a`). Inside an argument list or a literal, a `,` ends a one-line body instead and starts the next item, even when the list goes over several lines: `run(fn(): note('a'), 2)`, `H{f: fn(): note('h'), n: 1}`, `add(o ?else: panic('none'), 2)`. To assign more than one value in a lambda there, write its body as an indented block. `run(fn(): a, b = b, a)` is the parse error 'A `,` in an argument list ends the one-line body of a lambda before it. Write the body as an indented block to assign more than one value.'

Functions, sources, expressions and types have size limits. Exceeding a limit is a compile error.

These limits apply to a function:
* A function body, including the main block, can hold at most 256 locals. Parameters and the hidden temporaries that the compiler creates count towards that limit.
* A function signature can have at most 255 parameters.
* A single branch (the body of a loop, an `if` or a `switch` case) can span at most 32767 bytecode slots, roughly 8000 simple statements. A plain `if` body without `else`, and the body of a loop whose condition is one comparison, can span 65535.
* The parameters, locals and temporaries of one function can take at most 65535 slots of 8 bytes, about 512 KiB. More is the error 'The function's locals and temporaries are too large. ...'.
* A lambda can capture only the locals in the first 32768 of those slots. Capturing one after them is the error 'A lambda can capture only the locals in the first 32768 slots of a function frame. ...'.

Move part of a long body into another function. Keep large data in a slice (`[]T`), which lives on the heap.

A source can be at most 16 MiB (16777215 bytes). Each module and each string given to `cy.eval` counts on its own. A longer one is the error 'The source is N bytes. A source can be at most 16 MiB ...'.

Expressions and statements can nest at most 256 levels. Deeper code is the error 'The code nests too deeply. ...'. Hold inner parts in local variables or move them into functions. The levels are counted like this:
* Each operand, argument, parenthesis and block is a level.
* Each `and` or `or` of a chain is a level, and so is each link of `s.trim().lower()`.
* The links of a chain of arithmetic or bitwise operators such as `a + b + c` are not levels. Such a chain can have about 990 operands, the limit of the parser.
* A chain whose operators call functions (`str` `+`, an operator method) also keeps a hidden temporary for each operator. It stops at the locals limit, about 250 operands.

A struct can have at most 255 fields, and a choice at most 256 cases. A value type (a struct, a vector `[N]T`, an option, a result or a choice) can be at most 65535 bytes: `[8191]int` and `[65535]byte` are the largest vectors. A larger type is the error 'The type `X` is too large: it has N bytes, and a value can have at most 65535. ...'.

A list, map or set literal has no such size limit. Elements past 65535 bytes go into a list on the heap, so a script can carry a table of 100000 constant entries. Elements that call functions compile more slowly, and a large literal in the body of a loop can pass the branch limit above.

Two kinds of literal keep the 65535-byte limit:
* A span literal kept in a local (`sp := [&]int{...}`), whose elements live in the function frame. The error is 'A span literal that a local keeps holds its elements in the function frame, ...'.
* A literal of elements that cannot be copied (`Array[Array[int]]{...}`). The error is 'The literal has N elements of `T`. Elements that cannot be copied are held in the function frame, ...'.

### `var` declaration.
When a local variable is declared with `var`, a type specifier is required. `var a = 123` is an error that points to `a := 123`: 'Expected a type for the variable. Write `a := 123` to infer the type, or `var a T = 123`.'
The initializer must satisfy the type constraint:
```cy
-- Correct.
var a float = 123.0

-- CompileError. Expected `float`, found `str`.
var b float = 'hello'
```

Sometimes, the `var` declaration can be simpler and more readable than an equivalent `:=` declaration:
```cy
var action ?str = switch color:
    case .green => 'go'
    case .red => 'stop'
    else => none
```

`undef` declares a variable without a value. For a type without cleanup (`int`, `[100]byte`), the bytes are left as they are, and reading them before a write gives whatever was there.

A variable of a type that needs cleanup (`str`, a slice, an object, a record with such a field) has no value until its first assignment. That assignment destructs nothing, and a variable that never gets one is not destructed. Reading such a variable before its first assignment is an error, and so is taking its address (`*s`): '`s` has no value yet: it was declared with `undef` at 2:17. Assign it a value first.' A top level variable of the REPL cannot be declared with `undef` when it has such a type.

The first assignment belongs to the block that declares the variable, since a branch or a loop could leave it without a value. In an inner block it is the error 'Cannot assign to `s` here. It has no value yet (`undef` at 2:17) and is declared in an outer block, so a path could leave it without one. Assign it in the block that declares it.' Choose the value with an `if` or `switch` expression instead:
```cy
var name str = undef
name = if (verbose) 'long name' else 'name'
```

### Variable scopes.
Local variables exist until the end of their scope. Each block has their own variable scope.

Variables declared in the current scope will take precedence over any parent variables with the same name. This is also known as variable shadowing:
```cy
fn foo():
    a := 234

    if true:
        -- New `a` declared.
        a := 345

        print(a) 
        --> 345

    print(a)
    --> 234
```

A call of a function that returns nothing has no value to keep, so declaring a variable or a constant with it is a compile error. Write the call as a statement:
```cy
fn log(msg str):
    print(msg)

x := log('hi')
--> error: The expression has no value, so `x` cannot be declared with it. Write the expression as a statement of its own.
```
A `void` that is written out is allowed (`var x void = log('hi')`), and so is `_ = log('hi')`. Inside a template, `x := f(a)` is also allowed when the result type turns out to be `void` for the type arguments.

### `global` variables.
Global variables live until the end of the program and can be accessed from any context (unless they have a private modifier). Globals are considered *unsafe*.

Global variables are declared with `global` and require a type specifier:
```cy
global a int = 123

fn foo():
    print(a)    --> 123
```

A global whose type holds heap values belongs to the main thread: a spawned thread that uses it panics (see [Globals and threads](#globals-and-threads)).

A global cannot have a borrow type (`&T`, `?&T`, a borrow container such as `OpaqueFunc[F]`), since it would outlive the local that it borrows. Use an owned type such as `^T`.

The initializer of a global variable can use the global variables that are initialized before it:
```cy
global a int = 123

global b int = a + 1
```

A global initialized from another global holds a copy of its value, like an assignment: `global ys []int = xs` copies
the list, and `global cur ^H = a` retains the object. A value that cannot be copied (`Map`, a `NoCopy` type) is the
compile error 'Cannot copy `Map[str, int]`: a member of the type implements `NoCopy`.'

Using a global that is initialized later, or the global itself, is a compile error:
```cy
global b int = a + 1
--> error: The initializer of `b` accesses the global `a`. `a` is initialized after `b`.

global a int = 123
```

Global variables are initialized before the main block runs, in a fixed order. The globals of a module are initialized in the order that they are declared.
The following would invoke `load_a` before `load_b`:
```cy
global a int = load_a()
global b int = load_b()
```

A module is initialized after the modules that it imports with `use`, so a function of an imported module sees the globals of its module initialized. At the end of the program, modules are deinitialized in the reverse order. The globals of a module are deinitialized in reverse order too: the last declared is the first to go. See [Deinitializers](#deinitializers).

The functions that an initializer calls follow the same rule as the initializer. They can read and write the globals that are initialized before it. Reaching a global that is initialized later, or the global that is being initialized, is a compile error:
```cy
global a int = load_a()
--> error: The initializer of `a` can reach `load_a`, which accesses the global `b`. `b` is initialized after `a`.
global b int = 123

fn load_a() -> int:
    return b + 1
```
Declare `b` before `a` to fix the error.

The check follows the functions that are called by name, including operators, `@init` and `@deinit`. It does not know the target of a call through a function value or a trait. When an initializer can reach such a call, every function that is used as a value (a lambda, a function assigned to a variable or passed as an argument, a generator) and every method that implements a trait counts as reachable. The check does not look at conditions either, so an access that never runs at initialization is still an error.

Circular references between initializers are not possible. One of the two globals is initialized first, and its initializer cannot use the other:
```cy
global a int = b
--> error: The initializer of `a` accesses the global `b`. `b` is initialized after `a`.

global b int = a
```

An `#[extern]` global cannot be used in a global initializer.

## Constants.
Constants are declared with a const evaluated expression:
```cy
const pi float = 3.14159265358979323846264338327950288419716939937510
```

A type is not a constant value: `const T type = int` is the error 'A constant cannot have the type `type`. Declare a type alias: `type T = ...`.'. Declare a [type alias](#type-aliases) instead.

The type specifier is optional and can be inferred from the expression:
```cy
const empty = ''

const lib = switch meta.system():
    case .linux => 'mylib.so'
    case .windows => 'mylib.dll'
    case .macos => 'mylib.dylib'
    else => meta.unsupported()
```

A constant can be a struct or a fixed array, including one that holds strings. It is copied at each use, so a copy is a value of its own. Writing to an element or a field of the constant itself is a compile error:
```cy
type Field:
    name str
    max  float

const Fields = [2]Field{
    {name: 'Width', max: 10.0},
    {name: 'Price', max: 100.0},
}

for Fields |f|:
    print(f.name)
Fields[0].name = 'x'  --> error: Cannot assign to a part of the constant `Fields`. ...
```

A newtype and other tuples can be constants too, including in a table. The short `{...}` form takes the type of the field, also when the field is an option:
```cy
type Cents(int)

type Coin:
    name str
    cents Cents

const Dime = Cents{10}
const Coins = [2]Coin{
    {name: 'quarter', cents: Cents{25}},
    {name: 'nickel', cents: {5}},
}
```
A struct with named fields takes them by name here too: `const A = Pt{1, 2}` is 'Expected an initializer with fields.' A type whose literal runs its `@init_sequence` cannot be made at compile time yet: 'Cannot make a `L` from this initializer at compile time.'

A choice value can be a constant too, alone or as a field or an element. A `cunion` value cannot: 'A `cunion` value cannot be made at compile time.'
```cy
type Shape enum:
    case none
    case circle float
    case label str

const Unit = Shape.circle(1.0)
const Marks = [2]Shape{Shape.label('a'), Shape.none}
```

You can also use a constant where an option of its type is expected, such as a `?time.Duration` field of options:
```cy
const Timeout = time.seconds(10)

conn := net.connect(host, 43, {timeout: Timeout})!
```

An option in a constant takes a value of its child type as at runtime, including a string literal. This holds for `const Z ?str = 'z'`, a `?str` field (`P{s: 'a'}`), a choice case of `?str` (`Shape.opt('o')`) and a compile-time function that returns `?str`.

A method that changes its receiver (`fn (&&T)`) and an exclusive borrow `&&C` would change a copy too, so both are compile errors on a constant or a part of it. Copy the constant to a local (`f := Fields[0]`) to change the copy:
```cy
Fields[0].rename('x')  --> error: Cannot exclusively borrow a part of the constant `Fields`, which is copied at each use. Declare it with `global` to change it.
```

A constant can name a function, also an expanded template or a function of a type. It can be called at compile time too, and it is the function itself where a function value is expected. A type `fn(...) -> R` picks one of several overloads:
```cy
fn double(n int) -> int:
    return n * 2

fn same[T Any](a T) -> T:
    return a

const Twice = double
const SameInt = same[int]
const Typed fn(int) -> int = double

print(Twice(4))         --> 8
const Ten = Twice(5)
print(SameInt(Ten))     --> 10
print(Typed(3))         --> 6
```
A function cannot be a field or an element of a constant yet: `const Ops = [2]fn(int) -> int{double, double}` is the error 'Expected type `fn(int) -> int`, found `funcsym(int) -> int`.' Use `global` there. A constant cannot have the type `Func[fn(int) -> int]` or `?fn(int) -> int` either.

A slice cannot be a constant. Its copies share one buffer until it grows, so a change through one copy would show in the others. The error suggests the fixed array of the same length, and the language server offers that edit. Use `global` for a list that changes:
```cy
const names = []str{'a', 'b'}
--> error: A slice cannot be a constant, because its copies share one buffer. Use a fixed array `[2]str`, ...
```

A constant can also be declared in a function body or a block. It is visible from its declaration to the end of its block, like a local variable, so a table that only one function reads stays next to that function:
```cy
fn ordinal(n int) -> str:
    const Words = [_]str{'first', 'second', 'third'}
    return if (n <= Words.len()) Words[n - 1] else '%{n}th'

print(ordinal(2))   --> second
print(Words)        --> error: Undeclared variable `Words`.
```

A local constant is still known at compile time. A type expression and the next constant can read it, a lambda in the block sees it, and a template function gets it in each instance:
```cy
fn counts(text str) -> [5]int:
    const Vowels = [_]byte{'a', 'e', 'i', 'o', 'u'}
    const N = Vowels.len()
    res := [N]int(0)
    for text |c|:
        if Vowels.index(c) |i|:
            res[i] += 1
    return res
```

A local constant cannot read a local variable or a parameter, since their values are only known when the function runs. Declare a local variable instead:
```cy
fn f(n int) -> int:
    const K = n * 2
--> error: The constant `K` is known at compile time, so it cannot read the local `n`. Declare it with `K := ...`.
```

A local variable hides a top-level constant of the same name also where a value is needed at compile time. With `const s = 5` at the top level and `s := 'abcd'` in the function, `const K = s`, an array length `[s]int` and an argument for a compile-time parameter (`fn g(%N int)`) read the local, so they are compile errors ('The local `s` hides the top-level `s` here, and its value is not known at compile time.'). A `g` with a runtime overload takes that one. A struct field's default value still reads the top-level `s`, and a local named like a type (`str := 'x'`) does not hide the type in a type position.

A local constant hides a top-level constant of the same name in its block only. Two constants of one name in the same block, or a constant with the name of a local variable, are compile errors ('`K` is already declared in this block.', '`k` is already a local variable.'). A local constant cannot belong to a type (`const Shape.Max = 3`). Declare that one at the top level.

## Reserved identifiers.

### Keywords.
There are `35` keywords. They are reserved, so none of them can be the name of a variable, a function or a type. This list categorizes them:

- [Control flow](#control-flow): [`if`](#if-statement) [`else`](#if-statement) [`switch`](#switch-matching) [`case`](#switch-matching) [`while`](#conditional-while) [`for`](#for-range) [`break`](#break-statement) [`continue`](#continue-statement) `pass` [`or`](#or-expression) [`and`](#and-expression) [`begin`](#begin-block)
- [Operators](#operators): `not` [`as`](#type-casts)
- [Variables](#variables): [`var`](#local-variables) [`global`](#global-variables) [`const`](#constants)
- [Functions](#functions): `fn` `return`
- [Ownership](#value-ownership): [`move`](#moving) [`scope`](#scope-parameter) [`sink`](#sink-parameter)
- [Concurrency](#concurrency): [`yield`](#generators) [`fiber`](#fibers) [`suspend`](#suspend-and-resume) [`spawn`](#spawn-threads). `generator` is a modifier in front of `fn` and is not reserved. [`scope`](#scope-block) also starts a block of fibers (`scope |s|:`).
- [Types](#custom-types): `type` `with` [`enum`](#enums) [`trait`](#traits) [`cstruct`](#c-structs) [`cunion`](#c-unions) [`fnsym`](#fnsym-type)
- [Error handling](#error-handling): [`try`](#unwrap-block)
- [Modules](#modules): `use`

### Contextual keywords.
These keywords only have meaning in a certain context. Outside it they can be names.
- [Methods](#methods): `self` `Self`
- [Types](#custom-types): [`struct`](#structs)
- [Functions](#functions): `void`

### Literals.
- [Boolean literal](#booleans): `true` `false`
- [Error literal](#error-literal): `error` (not reserved: it can be a name)
- None: `none`
- Undefined: `undef`

## Operators.
The following operators are supported.
They are ordered from highest to lowest precedence.
All infix operators have left-to-right associativity.
All prefix operators have the same precedence and right-to-left associativity, except `not`, which has its own row.

|Operator|Kind|Description|
|---|---|---|
| `()` | special | Grouping. |
| `.` `?.` | infix | Accessor. `?.` is `none` for a `none` option, see [Optional chaining](#optional-chaining). |
| `[]` | special | Indexing. |
| `as` | prefix | Type casting. |
| `!` | prefix | Logic not. |
| `~` | prefix | Bitwise not. |
| `^` | prefix | Lift. |
| `&` | prefix | Borrow. |
| `*` | prefix | Address of. |
| `**` | infix | Power or repeat. |
| `/` `%` `*` | infix | Division, modulus, multiplication. |
| `+` `-` | infix | Addition, subtraction. |
| `<<` `>>` | infix | Bitwise left shift, right shift. Append. |
| `&&` | infix | Bitwise and. |
| `~` | infix | Bitwise exclusive or. |
| `||` | infix | Bitwise or. Union of error sets. |
| `>` `>=`<br/>`<` `<=`</br>`!=` `==` | infix | Greater, greater or equal, less, less or equal, not equals, equals. |
| `not` | prefix | Logical not. |
| `and` | infix | Logical and. |
| `or` | infix | Logical or. |
| `..` | infix | Range. |
| `?else` `!else` | infix | Default value for an optional or a result. The right side takes the rest of the expression, so `opt ?else '' == 'x'` compares the default. Write `(opt ?else '') == 'x'`. `!else` is written without a space: `f()! else` unwraps with `!`, and the `else` belongs to an `if` expression (`if (c) f()! else 0`). |

The bitwise operators have the precedence order of Python and Rust:
* The shift operators are below the arithmetic operators. `1 << n - 1` is `1 << (n - 1)`, and `xs << x + 1` appends `x + 1` to an array.
* `&&`, `~` and `||` are below the shifts and above the comparisons, in that order. `flags && 1 << bit` is `flags && (1 << bit)`, `a || b && mask` is `a || (b && mask)`, and `x && 0xff == 0` is `(x && 0xff) == 0`.

Operands are evaluated from left to right, and so are the elements of a literal and the arguments of a call. A variable, a field, an element, a global or a place behind a borrow is read at its turn in that order. A later operand that changes it does not change the value on the left:

```cy
fn inc(p &int) -> int:
    p.* += 1
    return 0

n := 7
print(n + inc(&n))      --> 7
print(n)                --> 8
ys := []int{n, inc(&n)} -- {8, 0}
```

A call that returns a borrow runs at its turn too: in `xs[1].join(first(&o), second())`, `first` runs before `second`. So does an index or a key in the place of a borrow: `twor(&rs[pr(0)], pr(1))` calls `pr(0)` first. A reference is read at its turn too. In `show(r, set(&&r))`, `show` gets the object that `r` had before `set` replaced it, and the object lives until the end of the statement. A result that borrows from it cannot be kept: `s := pick(r, set(&&r))` is the error 'The result borrows from `r`, but a later argument of this call can replace `r`. Compute that argument in a statement before this one.'

A method takes its receiver by borrow, so the receiver is read when the method runs. In `s.concat(put(&&s))`, the method sees what the argument changed. So does an operator method on the left (`a + f(&a)` for a type with `` fn (&A) `+` ``). A `str`, a `^T` or a `Func` on the left of an operator is still read at its turn when a global holds it or it is behind a `^T`, since a copy of it costs nothing: `Log = Log + note('x')` appends to the `Log` from before `note` ran, and `Name == rename()` compares the old name.

### Arithmetic operators.
The following arithmetic operators are supported for [numeric data types](#numbers).
Some types such as `math.Vec` and `math.Mat` also overload these operators.
```cy
1 + 2     --> 3   (Addition)
100 - 10  --> 90  (Subtraction)
3 * 4     --> 12  (Multiplication)
20 / 5    --> 4   (Division)
2 ** 4    --> 16  (Power)
12 % 5    --> 2   (Modulus remainder)
-(10)     --> -10 (Negative)
```

An integer and a float can be mixed. The integer converts to the type of the float, whichever side it is on, and the result is a float. An `f32` with a `float` gives a `float` the same way:
```cy
i := 7
f := 2.5
print(i * f)      --> 17.5
print(f * i)      --> 17.5
print(i + 0.5)    --> 7.5
print(i / 2)      --> 3    (Both are integers: integer division.)
print(i / 2.0)    --> 3.5
```
An expression made only of number literals has no type of its own yet. It is computed as the type that is expected: the declared type, a parameter, or the float on the other side of the operator. A float literal in it makes all of it a float. With anything else in the expression, such as a variable or a call, the literals beside it stay integers. The order of the operands does not matter, and a `const` gives the same value:
```cy
var a float = 7 / 2           -- 3.5
var b float = 7 / 2 + i / 2   -- 6.0  (`i` is an integer: 3 + 3, then converted)
c := 7 / 2                    -- 3
d := 7 / 2 + 1.0              -- 4.5
e := 7 / 2 + f                -- 6.0  (3.5 + 2.5)
```
Bitwise operators compute integers in any case: `var x float = (1 << 3) / 16` is 0.5.

An expression made only of integer literals is computed exactly and then takes the integer type that is expected: the declared type, a parameter, or the integer on the other side of the operator, whichever side it is on. A value that does not fit is the compile error 'The integer literal does not fit the target type.' That includes a negative value for a raw type such as `byte` or `r64`.

`~` and `>>` work on the bits of the expected type. A bitwise expression can set the top bit of a signed type (`var m i32 = 1 << 31`), as a plain hex literal can:
```cy
var n byte = 100 * 3 / 2   -- 150
n + 2 * 8                  -- 166, a `byte`
2 * 8 + n                  -- 166, a `byte`
n && ~(1 + 2)              -- 148
100 * 3 + n                -- Error: 300 is not a `byte`. Write `100 * 3 + int(n)`.
n + -2                     -- Error: -2 is not a `byte`. Write `n - 2`.
```
A `const` gives the type and the value that the same expression has at run time. An expression that would panic at run time is a compile error in a `const`.

The float result of a mixed expression does not convert back to an integer. `i += f` and `var n int = i * f` report 'Expected type `int`, found `float`.' Write `int(i * f)`.

The bitwise operators take integers only, so `i && f` is an error. An operand that is not a number is an error on either side: `f + 'abc'` reports 'Expected `float`, found `str`.'

Integer division rounds toward zero, and the remainder `%` takes the sign of the left side, as in C, Go and Rust. To get a remainder in `0..m` for any sign, add `m` and take the remainder once more. To round a division up, or to the nearest, add to the left side first:
```cy
print(-7 % 3)                 --> -1
print(((-7 % 3) + 3) % 3)     --> 2
print((10 + 3 - 1) / 3)       --> 4    (10 / 3 rounded up)
print((1250 * 7 + 50) / 100)  --> 88   (87.5 rounded to the nearest)
```

### Comparison operators.
The following comparison operators are supported and evaluate to a [Boolean](#booleans) value.

The `==` equals operator returns true if the two values are equal. How the values compare depends on their type:
* Integers, booleans and other primitive values compare with their underlying bytes. A `float` compares as a number: `0.0 == -0.0` is `true`, and NaN is not equal to itself.
* The comparison recurses for composite types.
* For the `str` type, the underlying bytes are compared for equality.
* Slices (`[]T`), spans (`[&]T`), `Array` and fixed-size arrays (`[N]T`) compare their elements. They are equal when they have the same length and each pair of elements is `==`, whether or not they share a buffer.
* For reference types, the comparison checks that the two references point to the same value. To compare the values, write `a.* == b.*`.
* A type that declares a `==` method (see [Operator methods](#operator-methods)) compares with it, even as a field, an element or a payload.

`a != b` is `!(a == b)`.
```cy
1 == 1          --> true
1 == 2          --> false

a := 'abc'
a == 'abc'      --> true

la := []int{1, 2, 3}
lb := la
la == lb             --> true
la == []int{1, 2, 3} --> true
la == {1, 2}         --> false
la[1..] == {2, 3}    --> true
```
An element type with no `==` of its own, such as a trait object `^Dyn[Shape]`, is a compile error: '`^Dyn[Shape]` has no `==` operator.' A `float` element compares with `==` of `float`, so a slice that holds NaN is not equal to itself.

The not equals operator returns true if the two values are not equal.
```cy
1 != 1          --> false
1 != 2          --> true
```

Number types have additional comparison operators.
```cy
a > b           --> `true` if a is greater than b
a >= b          --> `true` if a is greater than or equal to b
a < b           --> `true` if a is less than b
a <= b          --> `true` if a is less than or equal to b
```

A comparison converts its operands like an [arithmetic operator](#arithmetic-operators) does. An integer converts to the type of a float on the other side, and an integer of a narrower type converts to the wider one. A signed integer on the left does not convert to a raw integer on the right, since that would read a negative value as a large one: `i8 < r64` is a type error. `symbol` and `error` values are not numbers and do not convert:
```cy
i := 7
print(i < 7.5)    --> true
print(i == 7.0)   --> true
print(7.0 == i)   --> true
```

### Logic operators.

The logical operators [`and`](#and-expression), [`or`](#or-expression), and `not` are supported.

The unary operators `not` and `!` perform negation on the boolean value:
```cy
not false     --> true
not true      --> false
!false        --> true
!true         --> false
```

`not` binds weaker than a comparison and tighter than `and` and `or`, as in Python. `!` binds as tightly as the other prefix operators:
```cy
not a == b      -- not (a == b)
not a and b     -- (not a) and b
!a == b         -- (!a) == b
```

### Bitwise operators.

The following bitwise operators are supported for `Int` and `Raw` number values.
```cy
-- and: any underlying bits that are set in both integers are set in the new integer.
a && b

-- or: any underlying bits that are set in either integer a or integer b are set in the new integer.
a || b

-- exclusive or: any underlying bits that are set in either integer a or integer b but not both are set in the new integer.
a ~ b

-- logical right shift: a's bits are shifted b bits to the least significant end. 
a >> b

-- arithmetic right shift: like `>>` but the sign bit fills the vacated bits. `(-8).asr(1)` is `-4`, `-8 >> 1` is a large positive integer.
-- A shift amount past the sign bit leaves only the sign: `-1` for a negative integer, otherwise `0`.
a.asr(b)

-- logical left shift: a's bits are shifted b bits to the most significant end.
a << b

-- not: a's integer bits are flipped.
~a
```

A shift amount of the width of the type or more shifts out every bit: `1 << 64` and `-1 >> 64` are `0`, `r16(1) << 16` is `0`, and `(-1).asr(64)` is `-1`. A negative amount counts as a large one, so `1 << -1` is also `0`. A narrow amount is read in its own width: for `r16` values, `x << n` looks at the 16 bits of `n`. A `<<` or `>>` evaluated at compile time gives the same value.

When the place of a `~` expression expects a wider integer type, the operand is converted to that type before its bits are flipped: `var z r32 = ~r16(5)` is `0xfffffffa`. To flip the bits in the width of the operand, assign the result to a variable first: `n := ~r16(5)` is `0xfffa`. A `float` target converts the result: `float(~5)` is `-6.0`.

A shift and `&& 1` read one bit, and shifting until nothing is left counts the bits a number needs:
```cy
n := 37                        -- 0b100101
print((n >> 2) && 1)           --> 1
len := 0
while (n >> len) > 0:
    len += 1
print(len)                     --> 6
```

### Operator overloading.
See [Custom types -> Operator methods](#operator-methods).

# Basic types.

<table><tr>
<td valign="top">

* [Booleans.](#booleans)
* [Numbers.](#numbers)
  * [Integers.](#integers)
  * [Floats.](#floats)
* [Strings.](#strings)
  * [Raw string literal.](#raw-string-literal)
  * [String literal.](#string-literal)
  * [Escape sequences.](#escape-sequences)
  * [String indexing.](#string-indexing)
  * [Searching.](#searching)
  * [Splitting and trimming.](#splitting-and-trimming)
  * [String concatenation.](#string-concatenation)
  * [Case conversion.](#case-conversion)
  * [String interpolation.](#string-interpolation)
  * [String formatting.](#string-formatting)
* [Symbols.](#symbols)
* [References.](#references)

</td>
<td valign="top">

* [Optionals.](#optionals)
  * [Wrap value.](#wrap-value)
  * [Wrap `none`.](#wrap-none)
  * [Unwrap or panic.](#unwrap-or-panic)
  * [Unwrap or default.](#unwrap-or-default)
  * [Optional chaining.](#optional-chaining)
  * [`if` unwrap.](#if-unwrap)
  * [`while` unwrap.](#while-unwrap)
* [Vectors.](#vectors)
  * [Partial vectors.](#partial-vectors)
* [Slices.](#slices)
  * [Sub-slices.](#sub-slices)
  * [Slice operations.](#slice-operations)
  * [Spans.](#spans)
  * [Passing a slice to a function.](#passing-a-slice-to-a-function)
* [Maps.](#maps)
  * [Map operations.](#map-operations)
  * [Changing a value in place.](#changing-a-value-in-place)
* [Sets.](#sets)
* [Heaps.](#heaps)
* [Implicit casts.](#implicit-casts)
* [Type casts.](#type-casts)
</td>
</tr></table>

[^top](#table-of-contents)

This chapter is an overview of commonly used builtin types.

## Booleans.
A `bool` type can be `true` or `false`.
```cy
a := true
if true:
    print('a is true')
```

## Numbers.

### Integers.
`int` (an alias for `i64`) is the default integer type.
It's encoded as 64-bit two's complement and represents integers in the range -(2<sup>63</sup>) to 2<sup>63</sup>-1.

Integer types are named according to how many bits they occupy: `i8`, `i16`, `i32`, `i64`

Raw integer types do not encode a sign bit. They include `r8`, `r16`, `r32` and `r64`. `byte` is an alias for `r8`.

While integer types are typically used for counting, raw integer types are intended to represent masks and raw memory.

Without a target type, a numeric literal will default to the `int` type:
```cy
a := 123
```

Other integer notations include:
```cy
a := 0xFF     -- Hexidecimal.
a = 0o17      -- Octal.
a = 0b1010    -- Binary.
```

An underscore can separate digits to make a long literal easier to read. It is optional and does not change the value. It must have a digit on both sides:
```cy
const PARAM_CAP r32 = 100_000
mask := 0xff_ff_00_00
bits := 0b1111_0000
ratio := 1_000.000_5
```

A decimal literal must fit in the target integer type. Without a target type that is `int` (64-bit signed), so `9223372036854775808` is a compile error instead of wrapping around.

Hexadecimal, octal and binary literals, and decimals with a `u` suffix, are 64-bit patterns:
```cy
a := 0xFFFFFFFFFFFFFFFF      -- -1
a = 18446744073709551615u    -- -1
var b r64 = 18446744073709551615
```

When the target is a `float` or `f32`, a hexadecimal, octal or binary literal converts by its unsigned 64-bit value. So `var f float = 0x10` is `16.0`, and `var g float = 0xFFFFFFFFFFFFFFFF` is `18446744073709551615.0`. Without a float target the literal is an `int` first, so `float(0xFFFFFFFFFFFFFFFF)` is `-1.0`.

A raw integer converts to a float by its unsigned value at every width. A float converts to a raw integer the same way, and the fraction is dropped. A negative value, a NaN or a value that does not fit the raw type panics:
```cy
var mask r64 = 0xFFFFFFFFFFFFFFFF
print(float(mask))                -- 18446744073709552000.0
print(r64(9223372036854775808.0)) -- 0x8000000000000000
print(byte(255.9))                -- 0xff
f := -1.0
print(r64(f))                     --> panic: The conversion to `r64` would lose data.
```

A string literal of one character evaluates as its Unicode code point if the target integer type is big enough:
```cy
-- Success.
var a int = '🐶'

-- error: Expected type `byte`, found `str`.
var b byte = '🐶'

-- Success.
var b byte = 'a'
```

Strings and other values can be converted to an `int` by using the type as a function:
```cy
a := '123'
b := int(a) 
```
`int(s)` gives 0 for a string that is not a number. To check the string, use `int.parse`. It returns `!int` and gives
`error.InvalidCharacter` or `error.Overflow`:
```cy
n := int.parse('42') !else 0
```
`int.parse(s, format)` reads the digits in the base of a `NumberFormat` (`.bin`, `.oct`, `.dec`, `.hex`). An optional `-` or `+` can stand in front, and hex digits can be in either case. A prefix like `0b` and digit separators are not digits, so the function reads back what `fmt(format)` writes. The format `.ch` panics:
```cy
print(int.parse('1011', .bin)!)     --> 11
print(int.parse('-ff', .hex)!)      --> -255
print(int.parse('0b11', .bin) !else -1)  --> -1
```
Use `!else |err|:` to tell the two errors apart and to say what is wrong with the input:
```cy
fn parse_bin(digits str) -> ?int:
    n := int.parse(digits, .bin) !else |err|:
        if err == error.Overflow:
            eprint('`%{digits}` is outside the range of a 64-bit int.')
        else:
            eprint('`%{digits}` is not a binary number.')
        return none
    return n
```

Integer types can perform [arithmetic](#arithmetic-operators), [bitwise](#bitwise-operators), and [comparison](#comparison-operators) operations.

#### Integer overflow.
`+`, `-`, `*`, `**`, unary `-` and `/` of a signed integer (`int`, `i32`, `i16`, `i8`) panic with 'Integer overflow.' when the result does not fit in its type. A wrong value never passes on silently. `int.min / -1` overflows too, but `x % -1` is always `0`. A constant expression that overflows is a compile error with the same message:
```cy
n := int.max
print(n + 1)           --> panic: Integer overflow.
print(i8(100) + i8(28)) --> panic: Integer overflow.
const k = int.max + 1  -- error: Integer overflow.
```

> _Background._ Before 0.5.0 a signed integer wrapped around silently. An overflow now stops the program where it happens, in every build mode. Swift and Nim make the same choice, as do Zig in its safe modes and Rust in debug builds. Wrapping is a method (`wrapping_add`) and not an operator such as `+%`, because it is rarely wanted.
Converting a float to an integer with `int(x)` cuts off the fraction (`int(-2.9)` is `-2`). NaN or a float outside of the range of `int` panics with 'The float is NaN or out of the range of `int`.' instead of giving some value. In a constant it is a compile error. `float(n)` and `int(x)` also work in a constant: `const max = float(MaxYears)`.

When a result may not fit, use `checked_add`, `checked_sub` and `checked_mul`, which return `none` instead of panicking. `checked_div` and `checked_rem` return `none` where `/` and `%` panic. Both do so for a zero divisor, and `checked_div` does so for `int.min / -1` too. `int.min.checked_rem(-1)` is `0`, like `%`. To tell a zero divisor from an overflow, check the divisor first:
```cy
type DivError error:
    case DivByZero
    case Overflow

fn divide(a, b int) -> DivError!int:
    if b == 0: return .DivByZero
    return a.checked_div(b) ?else return .Overflow

for [][]int{{7, 2}, {7, 0}, {int.min, -1}} |p|:
    n := divide(p[0], p[1]) !else |err|:
        print(err)   --> error.DivByZero, then error.Overflow
        continue
    print(n)         --> 3
```
When you want wrapping, as in a hash, a checksum or a random number generator, write `wrapping_add`, `wrapping_sub` and `wrapping_mul`:
```cy
-- The nth Fibonacci number, or `none` when it does not fit in an `int` (from `fib(93)` on).
fn fib(n int) -> ?int:
    a, b := 1, 0
    for 0..n:
        a, b = b, a.checked_add(b) ?else return none
    return b

print(int.max.wrapping_add(1) == int.min)  --> true
```
The raw integer types (`byte`, `r16`, `r32`, `r64`) hold bits for masks and memory, so their arithmetic wraps at their width. Shifts and bitwise operators never overflow.

A number larger than `int` can be kept in a slice of limbs, where each limb is a part of its digits. With limbs of 9 decimal digits, the product of a limb and a small factor still fits in an `int`. When the number is written out, `fmt` pads each limb to its 9 digits, except the one that is written first:
```cy
const LimbBase = 1_000_000_000

-- n! exactly, in limbs of 9 decimal digits, the lowest first.
fn factorial(n int) -> str:
    var limbs []int = {1}
    for 2..=n |k|:
        carry := 0
        for 0..limbs.len() |i|:
            x := limbs[i] * k + carry
            limbs[i], carry = x % LimbBase, x / LimbBase
        while carry > 0:
            limbs += carry % LimbBase
            carry /= LimbBase
    var out str = str(limbs.last())
    for limbs.len() - 1..>0 |j|:
        out += limbs[j - 1].fmt(.dec, {pad: '0', width: 9})
    return out

print(factorial(25))   --> 15511210043330985984000000
```

One raw type converts to another by its call. A wider type zero-extends (`r64(byte(200))`). A narrower one keeps the value when it fits. When it does not fit (`byte(r32(0x100))`), the call panics with 'The conversion to `byte` would lose data.'

### Floats.
`float` (an alias for `f64`) is the default floating point type. It's encoded as 64-bit IEEE 754.

Floating point types include: `f32`, `f64`

A `float` can represent integers between -(2<sup>53</sup>-1) and (2<sup>53</sup>-1). However, integers outside this range are not guaranteed to have a unique representation.

Decimal and scientific notations always produce a `float` value:
```cy
a := 2.34567
b := 123.0e4
```

An integer literal can evaluate to a target float type:
```cy
var a float = 123
```
An expression made of number literals only can do so too. All of it is computed as a float where a float is expected, or when it has a float literal. See [arithmetic operators](#arithmetic-operators).

Strings and other values can be converted to a `float` by using the type as a function:
```cy
a := '12.3'
b := float(a) 
```
`float(s)` also gives 0 for a string that is not a number. `float.parse` returns `!float` (`f32.parse` returns `!f32`) and gives
`error.InvalidCharacter` instead. It reads `'1.5'`, `'-2'`, `'.5'`, `'1e3'`, `'inf'`, `'infinity'` and `'nan'` (the words in any case),
and does not allow spaces around the number. It reads data, not Cyber literals, so `'1_000'` and `'0x10'` are not numbers here, and
`float(s)` gives 0 for them, as `int.parse` does:
```cy
x := float.parse('1.5') !else 0.0
y := float.parse('1_000') !else -1.0   -- -1.0
```

A float always converts to text that reads back as a float. `print`, `str(x)`, string interpolation and `x.fmt()` use the shortest
digits that give the same value, in plain decimals without an exponent. A finite value without a fraction gets `.0`, so the output
tells a `float` from an `int`. Infinity and NaN print as `inf`, `-inf` and `nan`. `f32` follows the same rule:
```cy
print(3.0)              --> 3.0
print(1.5)              --> 1.5
print(-0.0)             --> -0.0
print(1e21)             --> 1000000000000000000000.0
print(1e-7)             --> 0.0000001
print(1.0 / 0)          --> inf
print('%{float(7)}')    --> 7.0
print([]float{3, 5.5})  --> {3.0, 5.5}
print(3)                --> 3
```
`json.stringify` and `toon.encode` follow their own formats and write `3.0` as `3`.

Float types can perform [arithmetic](#arithmetic-operators) and [comparison](#comparison-operators) operations.

A comparison with NaN is `false`, except `!=`, which is `true`. To turn NaN away as well, write a check as the range that a value must be in, and negate it as a whole. The check `x <= 0 or x > max` would let NaN through:
```cy
x := float.parse(text.trim()) !else return none
if !(x > 0 and x <= max):
    return none
```

Count money in whole cents, so that sums are exact. Round once where a price comes in, and divide by 100 only to print it:
```cy
use math

fn cents(x float) -> int:
    return int(math.round(x * 100))

fn money(c int) -> str:
    return (float(c) / 100.0).fmt({places: 2, sep: ','})

print(money(cents(0.1) + cents(0.2)))   --> 0.30
print(money(189621))                    --> 1,896.21
```

## Strings.
The `str` type represents a sequence of UTF-8 code points. Each code point is stored internally as 1-4 bytes.

Strings are not validated by default. When you index for code points, an invalid codepoint is returned as the replacement character (0xFFFD).

Strings are **immutable**, so an operation on a string returns a new string.

Some string operations are SIMD accelerated.

### Raw string literal.
A raw string doesn't allow any escape sequences or string interpolation.

Backticks delimit a single line literal:
```cy
fruit := `apple`
s := `abc🦊xyz🐶`
```

A raw string takes its characters as they are, so the backtick character cannot be escaped:
```cy
-- TokenError.
s := `abc`xyz`
```

Triple backticks delimit a multi-line literal. It can also contain single backticks:
```cy
s := ```abc`xyz```
greet := ```Hello
World```
```

A multi-line raw literal suits a sample of text or code that has `%{` or backslashes in it, which a string literal would read as interpolation and escapes. A string constant can not interpolate, so a constant that holds `%{` as text is written raw. The line break right after the opening backticks belongs to the text. `trim_left()` drops it:
~~~cy
const Sample = ```
print('total: %{total}')
```
src := Sample.trim_left()   --> "print('total: %{total}')\n"
~~~

### String literal.
A string literal allows escape sequences and string interpolation.

Single or double quotes delimit a single line literal:
```cy
fruit := 'apple'
fruit = 'Miso\'s apple'
fruit = "Miso's apple"
sentence := '%{fruit} is tasty.'
```

Triple single or double quotes delimit a multi-line literal:
```cy
title := 'last'
doc := '''A single quote ' doesn't need to be escaped.'''
s := """line a
line "b"
line %{title}
"""
```
A single line literal cannot contain a line break. Write `\n` for one, or use a multi-line literal.

A string constant (`const Help = """..."""`) takes any of these literals and reads the escape sequences as a runtime string does.

A string literal can hold at most 65535 bytes. Each literal piece of an interpolated string counts on its own. A longer literal is a compile error. Split the text into several literals and join them at runtime.

### Escape sequences.
The following escape sequences are supported in string literals:

| Sequence | Code | Character |
| --- | --- | --- |
| `\0` | 0x00 | Null |
| `\a` | 0x07 | Terminal bell |
| `\b` | 0x08 | Backspace |
| `\e` | 0x1b | Escape |
| `\n` | 0x0a | Line feed |
| `\r` | 0x0d | Carriage return |
| `\t` | 0x09 | Horizontal tab |
| `\"` | 0x22 | Double quote |
| `\'` | 0x27 | Single quote |
| `` \` `` | 0x60 | Backtick |
| `\\` | 0x5c | Backslash |
| `\x??` | -- | Hexidecimal number |
| `\u{H..}` | -- | A rune by its code point, 1 to 6 hex digits, written as UTF-8 |

Any other character after a backslash is a compile error. Write `\\` for a backslash: `'TODO\\|Todo'`.

`\x` writes one byte, and `\u{}` writes one rune as its UTF-8 bytes. A surrogate (`D800` to `DFFF`) and a number beyond `10FFFF` are compile errors. So is a rune beyond `FF` for a `byte` literal.

Example:
```cy
print('\xF0\x9F\x90\xB6')    --> 🐶
print('\u{1F436}')           --> 🐶
print('caf\u{e9}')           --> café
```

### Strings from bytes.
`str(bytes)` copies a `[]byte` or `PtrSpan[byte]` into a string without checking the encoding.
`str.from_utf8(bytes)` checks that the bytes are valid UTF-8 and returns `error.Unicode` otherwise.
Use it for bytes that come from outside the program:
```cy
data := os.read_file_bytes('notes.txt')!
text := str.from_utf8(data) !else ''
if str.is_utf8(data):
    print('valid')
```
`str.from_utf8_lossy(bytes)` gives a string whatever the bytes are. Each byte that is not part of valid UTF-8 becomes U+FFFD (`�`), as `str.runes` reads them. Rust's `String::from_utf8_lossy` is different for a sequence that is cut short: it puts one U+FFFD for the whole sequence, and Cyber puts one for each of its bytes.

`s.escape()` shows these parts of a string as escapes:
* A control character becomes the escape of a string literal (`\n`, `\t`, `\e`, `\x01`, `\u{9b}` for a C1 control).
* A byte that is not UTF-8 becomes `\x??`.
* A backslash becomes `\\`.

Other runes stay as they are, including those that change the direction of text (U+202E).

Pass text from a server or a file through both functions before it goes to a terminal, so that an escape sequence in it cannot move the cursor or change the colors:
```cy
print(str.from_utf8_lossy([]byte{0x63, 0x61, 0x66, 0xe9}))    --> caf�
print('\e[31mred\a'.escape())                                  --> \e[31mred\a
```
To build a string from chosen bytes, collect them in a `[]byte` and make the string once at the end:
```cy
fn digits_of(text str) -> str:
    var digits []byte = {}
    for text |c|:
        if str.is_ascii_digit(c):
            digits += c
    return str(digits)

print(digits_of('4111 1111-1111 1111'))   --> 4111111111111111
```

### String indexing.
The index operator returns the `byte` at a given index:
```cy
a := 'abcxyz'
print(a[1])         --> b
print(a[1] == 'b')  --> true
print(a[1].fmt())   --> 0x62
```

`str(b)` turns a `byte` into the rune with the same value, like Go's `string(rune(b))`, and so do `print` and interpolation. ASCII stays one byte, and `0x80` to `0xff` become U+0080 to U+00FF (two bytes in UTF-8). `b.fmt()` gives the hex digits and `b.fmt(.dec)` the number.

Indexing operates at the byte level, so do not rely on it to iterate runes or to index by rune.
However, if the string is known to only contain ASCII runes (each rune occupies one byte), indexing returns the expected rune.

`for` over a string gives its bytes, so a letter of several bytes comes in pieces (`é` is `0xc3`, `0xa9`). `str.runes` gives the runes (`r32`), decoded from UTF-8. A byte that does not start a valid sequence gives the replacement rune `0xfffd`, and the next rune starts after that byte. `str(r)` turns a rune back into text, and so do `print` and interpolation. `r.fmt()` gives the hex number of the rune:
```cy
for 'añ🐶'.runes() |r|:
    print(r)                   --> a, ñ, 🐶
    print(r.fmt())             --> 0x61, 0xf1, 0x1f436

for '7x'.runes() |r|:
    if r >= '0' and r <= '9':
        print(int(r - '0'))    --> 7
```
A rune knows its kind by the tables of Unicode. The methods have the names of Go's `unicode` package:
* `is_letter`: a letter of any script
* `is_digit`: a decimal digit
* `is_number`: a number, including `½` and `Ⅻ`
* `is_space`, `is_upper`, `is_lower` and `is_punct`

`r.upper()` and `r.lower()` map one rune to one rune, so `ß` stays `ß`, while `str.upper` maps it to `SS`:
```cy
for 'Été 7, 세계!'.runes() |r|:
    if r.is_letter():
        print(r.upper())   --> É, T, É, 세, 계
```
An `r32` can hold a number that is not a rune: a surrogate (`0xd800` to `0xdfff`) or a number beyond `0x10ffff`. `r.is_rune()` tells whether it is a rune. `str(r)` writes a number that is not a rune as U+FFFD.

`r.len_utf8()` is the count of bytes of the rune in UTF-8, 1 to 4. For a number that is not a rune it is 3, the bytes of U+FFFD. With this count you can move a byte offset along a string without making a string of the rune:
```cy
s := 'añ🐶!'
at := 0
for s.runes() |r|:
    print('%{at}: %{r}')   --> 0: a, 1: ñ, 3: 🐶, 7: !
    at += r.len_utf8()
```
`str(runes)` turns a `[]r32` into a string at once. To rebuild a string rune by rune, collect the runes, change them and make the string at the end:
```cy
fn reverse(s str) -> str:
    var rs []r32 = {}
    for s.runes() |r|:
        rs += r
    rs.reverse()
    return str(rs)

print(reverse('Héllo, 세계!'))   --> !계세 ,olléH

-- A palindrome reads the same both ways, by its letters and digits, in any case.
fn is_palindrome(s str) -> bool:
    var rs []r32 = {}
    for s.runes() |r|:
        if r.is_letter() or r.is_digit():
            rs += r.lower()
    for 0..rs.len() / 2 |i|:
        if rs[i] != rs[rs.len() - 1 - i]:
            return false
    return true

print(is_palindrome('A man, a plan, a canal: Panama'))   --> true
```
A rune is a code point, so a letter written with a combining mark (`e` and U+0301) is two runes, and `reverse` puts the mark on another letter. There is no grapheme cluster segmentation.

`str.rune_at` returns the rune at a given byte index:
```cy
a := '🐶abcxyz'
print(a.rune_at(0)) --> 🐶
```

If the index does not begin a sequence of valid UTF-8 bytes, the replacement character (0xFFFD, 65533) is returned:
```cy
a := '🐶abcxyz'
print(a.rune_at(1).fmt()) --> 0xfffd
```

`str.seek` returns the n'th rune, counted from zero:
```cy
a := '🐶abcxyz'
print(a.seek(2))    --> b
```

Slicing also operates on byte indexes. It returns a view of the string at the given start and end (exclusive) indexes:
```cy
a := 'abcxyz'
b := a[0..3]
print(a[0..3])  --> abc
print(a[..3])   --> abc
print(a[1..])   --> bcxyz
```

### Searching.
`index` gives the byte index of the first match, and `last_index` that of the last one. Both return a `?int`, which is `none` when there is no match. `contains`, `starts_with` and `ends_with` answer with a `bool`. `count(needle)` counts the matches that do not overlap, and `count()` with no argument counts the runes:
```cy
s := 'one two two three'
print(s.index('two'))        --> 4
print(s.last_index('two'))   --> 8
print(s.index('four'))       --> none
print(s.contains('three'))   --> true
print(s.starts_with('one'))  --> true
print(s.count('two'))        --> 2
print('aaaa'.count('aa'))    --> 2
print('añ🐶'.count())        --> 3
```
An empty needle matches before and after each rune, as in Python and Go: `'añ'.count('')` is 3.

A byte index from `index` slices the string, so finding and cutting go together. This example finds the line that holds a byte, and its number:
```cy
text := 'first\nsecond line\nthird'
at := text.index('line').?
start := (text[..at].last_index('\n') ?else -1) + 1
end := at + (text[at..].index('\n') ?else text.len() - at)
print(text[start..end])            --> second line
print(text[..start].count('\n') + 1) --> 2
```

### Splitting and trimming.
`split(sep)` cuts a string at each `sep` into a slice. `trim()` takes the white space off both ends, and `trim_left` and `trim_right` with a list of characters (`trim_left({'-', ' '})`) take those off one end. Together they read the fields of a line of input:
```cy
parts := '7:30:05'.split(':')
print(parts)                  --> {'7', '30', '05'}
print(parts.len())            --> 3
print('  19.99 \n'.trim())    --> 19.99
print('2.50'.trim_right('0')) --> 2.5
```
Every `sep` cuts, so the pieces before a leading `sep`, between two in a row and after a trailing one are empty strings. Python's `s.split(',')` and Go's `strings.Split` do the same:
```cy
print('a,,b,'.split(','))     --> {'a', '', 'b', ''}
```
An empty `sep` cuts nowhere and gives `{s}`. Python raises an error in this case, and Go cuts between runes.

`split()` with no argument splits at runs of white space and leaves out the empty strings, as Python's `s.split()` and Go's `strings.Fields` do. It reads the words of a line however they are spaced:
```cy
print('  one  two\tthree\n'.split())   --> {'one', 'two', 'three'}
print('   '.split())                    --> {}

words := 0
for text.lines() |line|:
    words += line.split().len()
```

`split_once(sep)` cuts at the first `sep` only, like Rust's `split_once` and Go's `strings.Cut`. It gives a `StrSplit` with the `before` and the `after` side, or `none` when `sep` is not there. `split_once_last(sep)` cuts at the last one. Use them to read a key and a value, or a name and its extension, without a slice of pieces:
```cy
for {'host=example.com', 'port=8080=x', 'junk'} |line|:
    kv := line.split_once('=') ?else continue
    print('%{kv.before}: %{kv.after}')  --> host: example.com, then port: 8080=x

ext := 'report.tar.gz'.split_once_last('.').?
print(ext.after)                        --> gz
```
`strip_prefix(p)` and `strip_suffix(p)` give the string without `p` once, or `none` when it does not start or end with `p`. The names are Rust's. The result tells both whether `p` was there and what is left. `trim_left(p)` instead removes `p` as often as it repeats, and leaves a string that does not start with `p` as it is:
```cy
fn option_name(arg str) -> ?str:
    return arg.strip_prefix('--')

print(option_name('--verbose').?)       --> verbose
print(option_name('file.txt') == none)  --> true
print('main.cy'.strip_suffix('.cy').?)  --> main
```
A `for` over a string goes through its bytes. Check each one with `str.is_ascii_digit(c)` or another of the byte tests:
```cy
fn all_digits(s str) -> bool:
    for s |c|:
        if !str.is_ascii_digit(c):
            return false
    return s.len() > 0
```

### String concatenation.
Concatenate two strings together with the `+` operator or `str.concat`. 
```cy
res := 'abc' + 'xyz'
res = res.concat('end')
```

### String comparison.
`<`, `<=`, `>` and `>=` compare two strings by their bytes, like `str.compare`. `==` compares the contents:
```cy
'a' < 'b'       --> true
'a' < 'ab'      --> true
```
The operators also work through a borrow: `a < b` for `a &str` and `b &str`.

### Case conversion.
`lower` and `upper` map every letter by the case rules of Unicode, as Python's `str.lower` and Rust's `to_lowercase` do. A letter can become more than one, so the length can change. A capital sigma at the end of a word becomes the final `ς`:
```cy
'NAÏVE Café'.lower()    --> 'naïve café'
'Straße'.upper()        --> 'STRASSE'
'ΟΔΟΣ ΣΑΣ'.lower()      --> 'οδος σας'
'한국어 ABC'.lower()     --> '한국어 abc'
```
The rules of one language, such as the dotless `ı` of Turkish, are not applied. Bytes that are not UTF-8 stay as they are. To compare words without their case, compare their `lower()`:
```cy
fn same_word(a str, b str) -> bool:
    return a.lower() == b.lower()

same_word('Café', 'CAFÉ')   --> true
```

### Lines and padding.
`lines` splits a string at `\n` and `\r\n` and drops the line breaks. A line break at the end does not start another line, and an empty string has no lines:
```cy
'a\r\nb\n\nc\n'.lines()   --> {'a', 'b', '', 'c'}
''.lines().len()          --> 0
```

`lines` forgets whether the text ended with a line break, and takes `\r` away. A program that must give the text back as it was, such as a diff, splits at `\n` itself. A last part of `''` means that the text ends with a line break (`examples/text_diff.cy`):
```cy
parts := 'a\r\nb\n'.split('\n')   --> {'a\r', 'b', ''}
ends_nl := parts.last() == ''
if ends_nl:
    _ = parts.pop()
```

`pad_left` and `pad_right` add spaces, or a given one-rune `fill`, until the string has `width` runes. A longer string is returned as it is:
```cy
'ab'.pad_left(4)         --> '  ab'
'7'.pad_left(3, '0')     --> '007'
'ab'.pad_right(4, '.')   --> 'ab..'
```
A `fill` that is not one rune panics with 'Invalid argument.' The width counts runes, not display columns, so a wide character such as `한` counts as one.

### String interpolation.
String templates wrap expressions in `%{}`, which converts them to strings with the builtin `to_print_string`:
```cy
name := 'Rex'
points := 123
title := 'Scoreboard: %{name} %{points}'
```
String templates cannot contain nested string templates: `'%{'L%{n}'.len()}'` is an error. Assign the inner template to a variable first. The expression inside `%{}` is code, so it cannot contain a backslash escape such as `\"` outside of a string. Write a string there with the other quote: `"%{f('b')}"`.

`to_print_string` renders a struct as a record literal with its type name, a choice as its case with the payload, and a slice or vector as its elements. A string nested in one of those keeps its quotes:
```cy
type Point:
    x int
    y int
type Shape enum:
    case circle int
    case empty
print(Point{x: 1, y: 2})              --> Point{x: 1, y: 2}
print(Shape.circle(5))              --> Shape.circle(5)
print(Shape.empty)                  --> Shape.empty
print([]str{'a', 'b'})              --> {'a', 'b'}
print('%{[]Point{Point{x: 1, y: 2}}}') --> {Point{x: 1, y: 2}}
```
A reference prints its type name (`^Point`) and a `Ptr` prints its address.

A type that implements the `Display` trait gives its own text in place of the record form. The type declares `with Display`. A `text()` method alone does not change the text.

`str(x)`, `print`, `%{}` and `join` call the `text()` method of the type. They do so even for a value in a record, an option, a slice, a reference (`^Point`), a borrow and a `Dyn[Display]`. The REPL still shows the fields:
```cy
type Frac:
    with Display
    num int
    den int

fn (&Frac) text() -> str:
    return '%{self.num}/%{self.den}'

half := Frac{num: 1, den: 2}
print(half)                         --> 1/2
print('%{half} cup')                --> 1/2 cup
print([]Frac{half, {num: 3, den: 4}}) --> {1/2, 3/4}
print(str(^Frac{num: 1, den: 3}))     --> 1/3
```

A `Map` or `HashMap` renders its entries, and an `Array` or `ArrayStore` its elements. They do so even as a struct field, an option payload or an element.

Passing one by value moves it, so using the variable afterwards is the error '`m` was moved at ...'. Pass a borrow to keep using it. The text is the same either way. Any other borrow also renders the value it borrows:
```cy
m := Map[str, int]{a: 1}
a := Array[int]{1, 2}
print(&m)                           --> {'a': 1}
print(&a)                           --> {1, 2}
print('%{&Point{x: 1, y: 2}}')        --> Point{x: 1, y: 2}
print(a)                            --> {1, 2}, and `a` is moved
```

`dump` and `dump_str` render the same values over several lines for inspection. Each struct field or sequence element takes its own line. Slices, spans and vectors carry their type name, and scalars render like `print`:
```cy
dump([]Point{Point{x: 1, y: 2}})
--> []Point{
-->   Point{
-->     x: 1
-->     y: 2
-->   }
--> }
dump(&m)
--> Map[str, int]{
-->   'a': 1
--> }
```

### String formatting.
Formatting replaces `{}` placeholders with values converted to strings:
```cy
print('First: {}, Last: {}'.fmt({'John', 'Doe'}))
```

Alternatively, a custom placeholder can be specified:
```cy
print('if (%PH) {\n\t%PH}'.fmt('%PH', {cond, body}))
```

Values that can be formatted into a string typically have a `fmt` method:
```cy
x := 123
print(x.fmt(.hex))  --> 7b
```

A negative integer is written as a `-` and the digits of its magnitude, in every base and at every width. So `(-5).fmt(.bin)` is `-101`, even for an `i8`. `ufmt` writes the two's complement bits as an unsigned number: `(-5).ufmt(.hex)` is `0xfffffffffffffffb`.

An integer also takes a `NumberFormatConfig` with a minimum `width`, the `pad` rune and a digit separator `sep`. The separator goes between groups of 3 digits in decimal and of 4 digits in the other bases. The width counts the separators and the sign, and a `0` pad goes after the sign:
```cy
print(1234567.fmt(.dec, {sep: ','}))         --> 1,234,567
print(0xdeadbeef.fmt(.hex, {sep: '_'}))      --> dead_beef
print((-42).fmt(.dec, {pad: '0', width: 6}))  --> -00042
```

A float takes a `FloatFormatConfig`, which adds `places`, the number of digits after the point. It rounds the digits that `print` shows, not the binary value, half away from zero, so `2.675` gives `2.68`. Python and C round the binary value and give `2.67`. Without `places`, the digits are those of `fmt()`. The separator groups only the digits before the point:
```cy
print(1234.5.fmt({places: 2, sep: ','}))      --> 1,234.50
print(2.675.fmt({places: 2}))                --> 2.68
print(4.5.fmt({places: 2, width: 8}))         -->     4.50
```

For values whose size is not known ahead, use `digits` instead. It keeps the most significant digits, from 1 to 17. It rounds the same way and drops the zeros at the end of the fraction down to `.0`. A number with more than `digits` digits before the point, or whose first digit is 5 or more places after it, gets an exponent, as Python's `g` does, since the zeros that would fill those places look like digits: `120.0` with 2 digits is `1.2e2`, and `12.0` stays. `digits` cannot be given with `places`, and either one out of its range panics:
```cy
print(3.1068559611866697.fmt({digits: 6}))   --> 3.10686
print(0.000000621371192.fmt({digits: 6}))    --> 6.21371e-7
print(1.5e20.fmt({digits: 6}))               --> 1.5e20
print(37.0.fmt({digits: 6}))                 --> 37.0
```

`exp: true` always writes an exponent, and `exp: false` never does. The exponent has no `+` and no leading zeros, so the text reads back as a Cyber literal. With `places`, that many digits follow the point of the mantissa. Without `exp` and `digits`, `fmt` writes no exponent:
```cy
print(1.5e20.fmt({exp: true}))               --> 1.5e20
print(2.5e-7.fmt({places: 2, exp: true}))    --> 2.50e-7
print(1e21.fmt({digits: 1, exp: false}))     --> 1000000000000000000000.0
```

## Symbols.
A symbol literal is written `symbol.` followed by an identifier, in the way that an error value is written `error.Name`.
Each symbol has a global unique ID.
```cy
currency := symbol.usd
print(currency == symbol.usd)   --> true
print(currency)                 --> symbol.usd
print(currency.name())          --> usd
print(int(currency))            --> <unique ID>
```
A symbol does not need a declaration. The same name is the same value everywhere in the program.

A symbol is a name and not a number, so it does not convert to `int` by itself: `var n int = symbol.usd` is the error 'Expected type `int`, found `symbol`.' `int(currency)` gives the ID. The ID can differ from one version of a program to the next, so do not store it.

Earlier versions wrote a symbol literal as `@usd`. That is a compile error that names the replacement: 'Undeclared `@usd`. A symbol literal is written `symbol.usd`.'

## References.
A reference type is written `^T`, where `T` is the type of the value that the reference points to.
References are safe to use because the memory that they point to is [automatically managed](#shared-references).

Separating values and references gives you more control over how data is laid out in memory. For example, some types may benefit from compacted members to leverage cache locality and reduce object indirection.

The lift operator `^` lifts a value onto the heap and returns a reference to the new value:
```cy
i := 123
ref := ^i
```

The `.*` operator dereferences a `^T` and returns the value that it points to:
```cy
print(ref.*)      --> 123
```

A value that is meant to be initialized on the heap is usually constructed with the lift operator `^`. This avoids a copy of the underlying value:
```cy
pos := ^Vec2{x: 4, y: 5}
```

## Optionals.
An `Option` is a value type that provides **null safety** by forcing the inner value to be unwrapped before it can be used.

An option either holds `none` or wraps a `some` value.

> _Background._ In Cyber 0.3 `none` was a value that any variable could hold. Option types arrived in 2024 and the bare `none` value was removed soon after. Now only a `?T` can be empty, so the compiler knows every place where a value may be missing. The unwrapping form `if opt |v|:` follows Zig.

A type prefixed with `?` is the idiomatic way to declare an option type. The following `str` optional types are equivalent:
```cy
Option[str]
?str
```

### Wrap value.
A value is automatically wrapped into the inferred optional's `some` case:
```cy
var a ?str = 'abc'
print(a)    --> abc
```

An optional borrow `?&T` is a borrow container, like `&T`:
- It cannot be lifted with `^`.
- A function returns it with a `scope` parameter and a `scope` return type.
- A generator cannot take it as a parameter.

A result `!&T` is the same.

The option type's constructor can also wrap a value:
```cy
a := ?str('abc')
print(a)    --> abc
```

The type after `?` ends before the call or the initializer, even when it is a result type. `?!int(int.parse(s))` calls `?!int`, and `[]?int{1, none}` and `[]!int{int.parse(s)}` are slices. The argument is wrapped one level only: `?!int(1)` is a compile error, since an `int` is not a `!int`. At the start of an expression `!` is logic not, so `!int(x)` is `not int(x)`.

### Wrap `none`.
`none` is automatically initialized to the inferred optional's `none` case:
```cy
var a ?str = none
print(a)    --> none
```

The option type's constructor can also wrap `none`:
```cy
a := ?str(none)
print(a)    --> none
```

### Unwrap or panic.
The `.?` operator unwraps an optional. The current thread panics if the expression evaluates to the `none` case at runtime:
```cy
var opt ?int = 123

-- Success.
v := opt.?

opt = none

-- panic: Expected a value with the choice tag `1`, found `0`.
v = opt.?
```

### Unwrap or default.
The `?else` operator returns the unwrapped value, or a default value when the optional is `none`:
```cy
var opt ?int = none
v := opt ?else 123
print(v)     --> 123
```

An `?else` block executes a block of statements for the `none` case:
```cy
value := opt ?else:
    return error.Missing
```

A block of one `return`, `break` or `continue` can follow on the same line without `:`:
```cy
value := opt ?else return none
for items |item|:
    size := item.size ?else continue
```

In a function that returns nothing, a bare `return` ends the block, even inside a call or an argument list:
```cy
fn record(o ?int):
    seen.append(o ?else return)
    print(max(o ?else return, 0))
```

### Optional chaining.
`opt?.member` reads a field or calls a method of the payload. The result is `none` when `opt` is `none`, and the member as an option otherwise:
```cy
var name ?str = 'abc'
print(name?.len())      --> 3
name = none
print(name?.len())      --> none
```

The rest of the chain runs on the payload. When `opt` is `none`, `opt?.a.b(x)` does not read `.a`, evaluate `x` or call `.b`. `opt` is evaluated once. A member that is already an option is not wrapped again, so a chain of methods that return `?T` is a `?T`:
```cy
n := 5
print(n.checked_mul(3)?.checked_add(1))         --> 16
print(int.max.checked_mul(3)?.checked_add(1))   --> none
last := root?.next?.next?.name                  -- ?str
```

`?else` gives a default to the whole chain (`name?.len() ?else 0`). `.?` unwraps the member that it follows, so write `(name?.len()).?` to unwrap the chain. An operator takes the chain as an option, so `name?.len() + 1` is a compile error. A method that returns nothing makes a statement that runs only for a payload: `counter?.bump()`.

The left side must be an option or a borrow of one. A `&?T` or `&&?T` (a parameter `o &?str`, `for xs |&o|`) is read in place, and `&&?T` can call a `&&` method of the payload. `n?.checked_add(1)` with an `int` is the compile error 'Expected an option before `?.`, found `int`. The value is never `none`, so use `.`.' A result reports 'Unwrap a result with `!` (`f()!.x`), or give it a default with `!else`.'

A member that borrows from the option borrows from the variable that holds it, so the variable cannot be assigned while the result lives. A temporary option cannot be borrowed this way: `make()?.name_ref()` is the compile error 'The result of `?.` cannot borrow from a temporary option. Keep the option in a local first (`o := f()`, then `o?.x`).'

A chain is not a place: `b?.v = 2` is the parse error 'Cannot assign through `?.`: there is no place to assign when the option is `none`. Unwrap it with `.?` (`opt.?.x = 1`), which panics on `none`.'

The rest of the chain is evaluated conditionally. Like the default of `?else`, it therefore cannot move an outer variable ('Cannot move `xs` inside a `?.` chain: ...').

An option that is read from a variable stays there: `opt?.len()` reads the payload in place, even for a `NoCopy` payload. A new option (`make()?.close()`) is held for the chain, and a method that takes `self` by value moves the payload out of it.

`?.` is written together. Indexing through an option (`xs?[0]`) is not supported: write `if xs |s|:`.

### `if` unwrap.
An `if` statement can unwrap an optional value with the capture `|_|` clause:
```cy
var opt ?str = 'abc'
if opt |value|:
    print(value)    --> abc
```
When the payload is a `NoCopy` type, the capture takes it out of the option:
- An option that is read from a variable is [moved](#moving), so the variable cannot be used after the statement.
- `if make() |v|:` and `while it.next() |v|:` take the payload of a new value.
- `while o |v|:` with a variable `o` from outside the loop is an error, see [moving](#moving).
- An option in a member (`if s.opt |v|:`) is not moved: 'Cannot copy `?Foo`: a member of the type implements `NoCopy`.'

An `else` with a condition takes a capture the same way, so a chain of lookups tries one option after another. Its capture is a variable of that branch only:
```cy
fn find(xs []int, x int) -> ?int:
    for xs |i, y|:
        if y == x:
            return i
    return none

fn where(x int) -> str:
    if find({1, 2}, x) |i|:
        return 'first list, at %{i}'
    else find({3, 4}, x) |i|:
        return 'second list, at %{i}'
    else:
        return 'in neither'

print(where(4))     --> second list, at 1
```
An `else` with a capture can come after an `if` without one. A natural case for such an `else` is a regex capture group that may not take part:
```cy
part := regex.compile(`"([^"]*)"|-(\w+)`)!
for part.captures_all('"a b" -c') |c|:
    if c.get(1) |quoted|:
        print('phrase %{quoted.text}')
    else c.get(2) |word|:
        print('without %{word.text}')
```
`#else opt |v|:` does the same at compile time, after `#if`.

The capture unwraps the whole condition. An operand of `and` or `or` is a `bool`, so `if ok and s.index('=') |i|:` is a compile error. Put the unwrap in an `if` of its own:
```cy
if ok:
    if s.index('=') |i|:
        print(i)
```

### `while` unwrap. 
A `while` statement can unwrap an optional value with the capture `|_|` clause. The loop exits when it encounters `none`:
```cy
walker := dir.walk()
while walker.next()! |entry|:
    print(entry.path)
```

## Vectors.
A vector type is a static data structure that holds contiguous elements of the same type.
It is denoted as `[N]T`, where `N` is the size of the vector and `T` is the element type.

Vectors are constructed with the initializer expression:
```cy
a := [3]int{1, 2, 3}
```

The number of elements can be inferred with the generic type `[_]T`:
```cy
a := [_]int{1, 2, 3}
```

An initializer literal can infer the target vector type:
```cy
var a [3]int = {1, 2, 3}
```

The literal gives every element. A count that does not match the type is a compile error, including for an empty literal and for a vector inside a vector (`var m [2][2]int = {{1, 2}, {3}}`):
```cy
a := [4]int{1}
--> error: `[4]int` takes 4 elements, found 1. Write `[N]T(v)` for `N` copies of `v`, or `[_]T{...}` to count the elements.
```
For a vector of zeros write `[4]int(0)`.

Vectors can be indexed:
```cy
a[2] = 300
print(a[2])    --> 300
```

`[N]T(v)` makes a vector of `N` copies of `v`. A table of counts by letter is a vector indexed by the distance from `'a'`. A constant vector is a small set to look a value up in (`index`, `contains`):
```cy
counts := [26]int(0)
for 'hello' |c|:
    counts[int(c - 'a')] += 1
print(counts[int('l' - 'a')])   --> 2

const Vowels = [_]byte{'a', 'e', 'i', 'o', 'u'}
print(Vowels.index('o').?)      --> 3
print(Vowels.contains('y'))     --> false
```

### Partial vectors.
A partial vector is a vector that you initialize incrementally. Its uninitialized elements are unowned. The partial vector type, denoted as `[..N]T`, keeps track at runtime of how many elements are initialized, so that the vector can be properly deinitialized:
```cy
elems := [..4]Stateful{}
print(elems.len())   --> 0

-- No `Stateful` element is deinitialized.
```

Elements must be incrementally appended to the `PartialVector`. Indexing an element that has not been initialized panics the thread:
```cy
elems << Stateful()
elems << Stateful()

elems[3] = Stateful()
--> panic: The index 3 is out of bounds.
```

A partial vector has no `==`: `a == b` is the compile error '`[..4]Stateful` has no `==` operator.' Compare the elements one by one.

Copying a partial vector copies its initialized elements, up to its length:
```cy
var names [..3]str = {}
names << 'a'
copy := names
names[0] = 'z'
print(copy[0])       --> a
print(copy.len())    --> 1
```

A partial vector prints its initialized elements like a vector: `print(copy)` shows `{'a'}`.

## Slices.
A `Slice` type is a dynamic data structure that holds contiguous elements of the same type.
It is denoted as `[]T`, where `T` is the element type.
A slice grows when you insert elements and shrinks when you remove them.

Slices are constructed with the initializer expression:
```cy
arr := []int{1, 2, 3}
```

The initializer literal can infer the target slice type:
```cy
var a []int = {1, 2, 3}
```

Without a target type, a list literal is a `[]T` where `T` is the type of the first element. The other elements are not converted to it, so `{1, 'a'}` and `{1.5, 2}` are compile errors. Write `[]int{1, 'a'}` or `[]float{1.5, 2}` instead. An empty `{}` needs a target type:
```cy
names := {'a.py', 'b.py'}    -- []str
for {1, 2, 3} |n|:
    print(n)
```

A list literal uses braces. `['a', 'b']` is not a list literal: `[n]T` is a vector type.

The element type of a slice cannot be a [`NoCopy`](#moving) type such as `Array[T]`, because a slice copies its elements. (Two copies of a slice share the buffer until one of them is resized.) Use an `Array` for those types, which moves its elements:
```cy
xs := []Array[int]{}
--> error: A slice `[]Array[int]` copies its elements, so the element type `Array[int]` cannot be `NoCopy`. Use `Array[Array[int]]`, which moves them.

ys := Array[Array[int]]{}
ys.append(Array[int]{1, 2})
```

The first element of the slice starts at index 0.
```cy
print(arr[0])    --> 1
```

`[]T(n, v)` makes a slice of `n` copies of `v`. `last()` is the last element, `contains(x)` tells whether an element equals `x`, and `+=` appends an element or a whole slice:
```cy
flags := []bool(4, false)
print(flags)                    --> {false, false, false, false}

var steps []int = {7}
while steps.last() != 1:
    next := digit_square_sum(steps.last())
    if steps.contains(next):
        break                   -- a cycle
    steps += next
print(steps)                    --> {7, 49, 97, 130, 10, 1}

var merged []int = {1, 2}
merged += []int{5, 6, 7}[1..]
print(merged)                   --> {1, 2, 6, 7}
```
`+=` appends in place on a slice that a function borrows too. For a `rows &&[][]str` parameter, `rows.* += row` appends as `rows.append(row)` does.

A `str` has no room to grow, so `s += t` makes a new string each time. To build a text from many pieces, collect them in a `[]str` and join them once with `parts.join('')`.

A vector `[N]T` has the slice methods that read or reorder the elements in place: `contains`, `index`, `join`, `last`, `max`, `min`, `max_by_key`, `min_by_key`, `sort`, `sort_by_key`, `reverse` and `to_slice`. The other methods, such as `starts_with`, go through `[..]`, which gives a span of the vector:
```cy
const Functions = [_]str{'sin', 'cos', 'ln'}
print(Functions.contains('cos'))   --> true
print(Functions.join(', '))        --> sin, cos, ln
```

### Sub-slices.
You can slice a slice into smaller sub-slices. A sub-slice shares the element buffer of the original slice, so it reads and writes the same elements:
```cy
arr := []int{1, 2, 3, 4, 5}
print(arr[0..0])    --> {}
print(arr[0..3])    --> {1, 2, 3}
print(arr[3..])     --> {4, 5}
print(arr[..3])     --> {1, 2, 3}
print(arr[..])      --> {1, 2, 3, 4, 5}
print(arr[1..=2])   --> {2, 3}
```

A capture by borrow of a case payload (`switch arr[0]: case .s |&x|` of `[2]C` for a `C` with payloads) marks the
memory of the control until the last use of the capture, as a borrow into the buffer of a list does. The control can
be read through a borrow (`switch e.*` of `e := &arr[0]`) or be a payload itself (`arr[0].!inner`, `arr[0].?`). A
local that keeps a borrow of such an element of a vector, or into its payload (`e := &arr[0]`, `p := &arr[0].!s`,
`p := switch arr[0]: case .s |&x| => x`, `p := pay(&arr[0])`), marks the element until its last use, and a call that
takes one (`g(&arr[0].!s, &arr)`) marks it while it runs. A reorder meanwhile panics, as for the elements of a list.
This holds for a vector behind a borrow parameter or a field of `self` too (`pay(&a[0])` of `a &[2]C`,
`pay(&self.arr[0])`). An element at a computed index (`&arr[i].!s`) is marked through its whole vector. A later call of
the same statement that could reorder the vector first is the error '... borrows into a case element of a vector. A
later call or change in this statement could reorder the vector before the borrow is checked. ...'
(`a, k := &arr[0], rev(sp)`). A `scope` function of the program that is lent a value holding such a vector
(`fst(&arr)`, `w.first()` of `&self.arr[0].!s`) makes a local that keeps its result, or a call that takes it, mark that
whole value. A span of the elements that it returns (`sp(&&arr)` of `a[..]`) marks nothing, as a borrow through the
span is marked where it is taken. A vector behind a borrow in a field or behind a borrow of a borrow (`q.a[0]`,
`b.*[i]`) is marked too. A span
of the vector that reorders or replaces that element meanwhile (`sp.reverse()`, `arr.reverse()`, `rev(arr)` for a
`[&]C` parameter) panics: 'Cannot change `the order of the elements` while a local borrows `arr[0]`, ...'.

The start, the end, or both can be omitted. A missing start is `0` and a missing end is the length. A range without a start or an end is valid only as a slice index. Anywhere else (`r := ..3`, `for ..3 |i|`, `case ..5`) it is a compile error.

`a[i..=j]` includes the end: it is `a[i..j+1]`. A decreasing range (`..>`, `..>=`) cannot be a slice index.

A range outside a slice index or a `for` loop is a `Range{start, end}` value with an exclusive end. For example, `0..=3` is `Range{start: 0, end: 4}`. A decreasing range is only allowed in a `for` loop.

`r.within(n)` gives the range within a length `n`: an end of `int.max` becomes `n`, and a start or an end past `n` panics. `r.step_by(k)` iterates every `k`th value of a `Range` (see [`for` range](#for-range)).

An operation that grows a sub-slice, such as `append` or `insert`, clones the underlying buffer, and so does `remove` for any element but the last. The sub-slice then no longer points to the same elements as the original slice. `size_down`, `pop` and `clear` only make the sub-slice shorter, so they do not clone it:
```cy
arr := []int{1, 2, 3}
slice := arr[0..1]
slice[0] = 100
print('%{arr[0]} %{slice[0]}')   --> 100 100

slice += 4
slice[0] = 101
print('%{arr[0]} %{slice[0]}')   --> 100 101
```

A method that changes the elements of a sub-slice in place changes them in the original slice. Sorting a sub-slice sorts that part of the original:
```cy
var xs []int = {9, 5, 7, 1, 3}
xs[1..4].sort()
print(xs)          --> {9, 1, 5, 7, 3}
```

### Slice operations.
Here are some common slice operations:
```cy
arr := []int{234}

-- Append a value in place.
arr += 123

-- Other ways to append in place. `<<` is the same as `+=`, as for `Array`.
arr.append(123)
arr << 123

-- An element of a slice of slices or of a map, and a field, also append in place. A container whose
-- `@index` gives a copy (`ArrayStore`) reads the element, appends and writes it back with `@set_index`.
rows := [][]int(2, {})
rows[0] += 7

-- Inserting a value at an index in place.
arr.insert(1, 345)

-- Get the length.
print(arr.len())  --> 5

-- Sort the slice in place. Without a function, `sort` uses `<` of the element type.
arr.sort(|a, b| a < b)
arr.sort()

-- Sort by a key. Elements with the same key keep their order.
arr.sort_by_key(|a| -a)

-- The largest and the smallest element, or `none` when the slice is empty.
print(arr.max().?)    --> 345
print(arr.min().?)    --> 123

-- The element with the largest or the smallest key.
words := []str{'kiwi', 'fig', 'banana'}
print(words.max_by_key(|w| w.len()).?)  --> banana
print(words.min_by_key(|w| w.len()).?)  --> fig

-- Compare the elements.
print(arr == {345, 234, 123, 123})   --> true

-- Reverse the slice in place.
arr.reverse()

-- Iterating a slice.
for arr |it|:
    print(it)

-- Remove an element at a specific index in place.
arr.remove(1)
```

`sort` and `sort_by_key` are a stable merge sort. They take O(n log n) time, and elements that are not less than each
other keep their order.

A slice is also a stack and a queue. `pop()` removes the last element and returns it, or `none` when the slice is empty. A queue that only grows needs no removing: an index walks it from the front while the loop appends at the back.

A breadth-first search finds the nodes in the order of their distance from the start, and the slice ends up holding them in that order:
```cy
links := [][]int{{1, 2}, {3}, {3}, {}}

-- Depth-first, with a stack.
var stack []int = {0}
seen := []bool(links.len(), false)
while stack.pop() |node|:
    if seen[node]:
        continue
    seen[node] = true
    print(node)                   --> 0, 2, 3, 1
    for links[node] |next|:
        stack += next

-- Breadth-first, with a queue.
var order []int = {0}
found := []bool(links.len(), false)
found[0] = true
head := 0
while head < order.len():
    for links[order[head]] |next|:
        if !found[next]:
            found[next] = true
            order += next
    head += 1
print(order)                      --> {0, 1, 2, 3}
```

`max`, `min`, `max_by_key` and `min_by_key` return an option: `none` for an empty slice. They are also on `Array` and
`[&]T`.

Of equal elements or keys, they return the first one. This holds for `max` as well as for `min`, like Python's
`max(key=)` and Go's `slices.MaxFunc`. So `xs.index(xs.max().?)` is the index of the element that they return.

`max` and `min` need a `<` on the element type, and the `_by_key` forms need one on the key type: 'The key type `P` of
`max_by_key` has no `<` operator.' `key` is called once for each element.

They return a copy of the element, so they are not available for elements that cannot be copied ('`max_by_key` returns a
copy of an element, and the element type `Array[int]` cannot be copied.').

`first()` and `last()` read the ends and panic on an empty slice, like `xs[0]`. `get(i)` reads an element, or gives
`none` when `i` is out of range (negative or not less than `len()`). With it you can read an optional argument, or the
first element of a list that can be empty, without a length check. `count(pred)` counts the elements for which `pred` is
true (Rust `filter().count()`, Nim `countIt`). `any(pred)` tells whether `pred` is true for an element, `all(pred)`
whether it is true for every element (true for an empty list), and `index_by(pred)` gives the index of the first such
element or `none` (Rust `any`, `all`, `position`). These three stop at the first element that decides the result, and
`index(x)` finds a value instead. All of these methods are also on `Array`, `[&]T` and `[&const]T`, and an element that
cannot be copied is passed by borrow:
```cy
xs := []int{3, 1, 4, 1, 5}
print(xs.first())                --> 3
print(xs.get(9) ?else -1)        --> -1
print(xs.count(|x| x > 2))       --> 3
print(xs.any(|x| x > 4))         --> true
print(xs.all(|x| x > 1))         --> false
print(xs.index_by(|x| x > 3))    --> 2
```

`append`, `insert`, `remove`, `clear`, `size_down`, `size_up` and `+=` change the slice in place and return nothing.
`appended`, `inserted`, `removed` and `+` return a new slice and leave the receiver as it was:
```cy
arr := []int{1, 2, 3}
rest := arr.removed(0)
print(arr.len())   --> 3
print(rest.len())  --> 2
more := arr + 4
print(arr.len())   --> 3
print(more.len())  --> 4
```
Assigning the result of an in-place method (`arr = arr.append(1)`, `rest := arr.remove(0)`) is a compile error that
names the method to use. Dropping the result of a method that returns a new slice is a compile error too, because the
call then changes nothing (`arr.appended(1)` as a statement, `_ = arr.removed(0)`).

`appended`, `inserted`, `removed` and `+` take the buffer of the receiver instead of copying it when the receiver is a
variable and this is its last use. It is the last use when the statement uses the name only once and no later statement
of the block names it. The call then works like `move` followed by the in-place method, so `ys := xs.appended(4)` as the
last use of `xs` costs no copy. The result is the same, and the variable cannot be used after that anyway.

When another value shares the buffer, the result gets its own copy as before. The body of `#for` does not take the
buffer.

A statement that assigns the result to the receiver (`xs = xs.appended(v)`, with no other use of `xs` in it) takes the
buffer too, even in a loop body. Building a list this way therefore does not copy it for each element. The same holds in
two more cases:
- A multiple assignment does this for each of its variables (`xs, n = xs.appended(v), n + 1`). Its right side can move
  the variable that it assigns (`r, n = eat(move r), n + 1`).
- A member of a variable or of the `&&T` receiver of a method gives its buffer (`self.xs = self.xs.appended(v)`) when
  the variable is not borrowed and the arguments do not name it.

Copies of a slice share its buffer until one of them resizes. An in-place resize of a slice whose buffer another value
also holds (`ys := xs`, a sub-slice) first copies the buffer, so the other value keeps its elements and its length.
Writing an element (`xs[0] = v`, `sort`, `reverse`) does not copy: every value that shares the buffer sees it.

Replacing an element frees what a borrow into the old one points to, even when the borrow was taken through another
copy. The compiler checks the borrows of one name. The copies are checked at runtime.

For the runtime check, the elements that a slice sees are marked while a borrow into them is in use. This is only done
for a slice whose elements are managed. The cases are:
- A variable keeps a borrow into the elements (`t := &xs[0][0]`). This includes a variable of an outer block that an
  inner block assigns (`if c: best = &xs[i][0]`) and a copy of such a variable (`other := best`).
- A `for xs |x|` or `for xs |&x|` loop runs. A loop over a list in what a `scope` call returns (`for g0(&g).ns |&x|`,
  `for b.fst().ns |&x|`) holds the lists that the call is lent.
- A call runs that got a borrow into an element as an argument (`go(&xs[0][0], xs)`). This includes a borrow that a
  `scope` call returns and that is passed on as it is (`h(1, t.fm())`, an exclusive `&&int`, `h(1, gp.fm())` of a
  global reference), a place or a span under it (`h(&t.fm().*)`, `h(&t.fit().ns[0])`, `hsp(t.fit().ns.span())`), and
  a span `hs(t.fs())` of `self.rows[0].span()`, also as an option or in a literal (`ho(t.fit())` for `r ?&It`). A span
  of the list's own elements still lets the callee write them (`hw(t.fs())`), and so does an exclusive result
  (`repE(t.el())` of `&&self.es`). A result in a list inside an element of a list that the call is lent, shared or
  exclusive, is the error '... so the borrow cannot be checked while the call that takes it runs. ...', as for a local
  (below).

Writing an element of a slice that sees marked elements then panics (`ys[0] = v` of `ys := xs`, `v[0] = v` of
`v := xs[0..1]`, `es[0] = v` in a function that got `xs`). So does a write into a slice that a call or a map returns
(`id(xs)[0] = v`, `m[key][0] = v`), and passing an element to a `&&` parameter (`ys[0].reset()`):
```cy
xs := [][]str{{'a', 'b'}, {'c'}}
t := &xs[0][0]
v := xs[0..1]
v[0] = {'z'}   --> panic: Cannot change `v[0]` while a local borrows `xs[0][0]`, which shares its memory, ...
```
A local or a loop that borrows an element holds all the elements that its slice sees. The element is found again at
the end of the statement, so its index is kept in the statement too. The same holds for an element that a `scope` call
borrows (`v := &inner(&ys[k + 1][0]).*`). The paths of a branch expression are read again only for the branch that
ran: `o := if (i < 1) &xs[i][0] else &d` with `i` 9 does not read `xs[9]`, and a map entry of a branch
(`&(if (m.contains(key)) &m[key] else &zs)[0].ns[0]`) is looked up only when that branch ran. The same holds for a
branch expression passed straight to a call (`g(if (b) &xs[i].ns[0] else &d)`), which marks the lists of the branch
that ran while the call runs, for one lent to a `scope` call (`v := &first(if (k == 0) &a else &b).ns[0]`), and for
a loop over the value of a branch (`for (if (k == 0) xs[0].ns.span() else d.span()) |v|` marks `xs` only when the first
branch ran), and for a `switch` over it whose case borrows from the control
(`switch (if (k == 0) &cs[0] else &cd).*: case .a |&it|`). A branch of an `if` or a `switch` expression or of `?else` that borrows an
element of an inner list at a computed index cannot be kept in a local, since the index of the branch that did not run
is not known (a computed index of the outermost list, `&zs[k + 1].ns[0]`, is fine):
`v := if (c) &ys[k + 1][0] else &ys[0][0]` is the error '`&ys[k + 1][0]` borrows into the elements of a list in a
branch that cannot be found again after the statement (a computed index or a call), ...'. So is a list that a `scope`
call returns in a branch, a `scope` call in a branch that lends a list at such an index (`&pk(&ys[i]).ns[0]` with the
capture `i` of a `switch` case), and a span in a branch of an inner list (`(if (c) spi(&ys) else spi(&zs))[0]`, where
`spi` returns `a[0].span()`). An element of a list that a branch borrows (`v := &(if (c) &ys[0] else &zs)[0].ns[0]`)
or spans (`v := &(if (c) ys[0].span() else zs[0].span())[0].ns[0]`, also `hh.items()`, `r.span()` of a borrow `r` and a
local span) holds the lists of both branches. A span that a branch gives can be kept as it is (`sp := if (i > 0)
rows[i - 1].span() else dflt.span()`): a borrow through `sp` in a later statement marks its buffer. The lists that hold
its list must be found again, so `if (c) cube[k + 1][0].span() else ...` cannot be kept, and neither can a span that a
`scope` function returns from a list two levels inside its argument (`h.aa[0].bs[0].items.span()`). A list that a branch
does not borrow itself (a local borrow `r`, a call, the option or the default span of `?else`) or one further inside the branch value
(`(if (c) w1 else w2).rows[0]`) cannot be found again, and keeping its element is the error '... borrows into the
elements of a list that a branch expression gives, ...': keep the value of the branch expression in a local first.
The same holds for such a branch given to a `scope` call whose result a local or a loop keeps (`v := &first(h.o ?else
&a).ns[0]` of an option field `h.o`, `os[1] ?else &a`, `inner(&os, n) ?else &a` of a call that returns an inner list):
'... gives a list that a branch expression cannot tell, so what the call returns from it cannot be checked.'.
So is a list that a `scope` call returns (`v := &firstl(&ys)[0].ns[0]` is the error '... borrows into the elements of a
list that cannot be found again after the statement, ...'), while `r := firstl(&ys)` and then `v := &r[0].ns[0]` is
checked. A loop or a `switch` case that reads an element of a list in what a `scope` call returned is the same error
(`for fh(&hs).its[0].ns.span() |v|`, `switch xc(&x).cs[0]:` with a case that borrows the payload: '... is in the elements
of a list that cannot be found again after the statement, so it cannot be checked while a loop or a case reads it.'). So is a list behind a reference that a global holds, lent to a `scope` call (`r := fstp(gp)`, `fstp(&gp.*)`,
`fstp(gq.?)` of `gq ?^P` or `fstp(gh.r)` of a field, for `gp ^P`, where `fstp` returns `&t.rows[0][1]`): the call holds a copy of the reference that ends with the statement.
Keep the reference in a local first (`q := gp`, then `r := fstp(q)`). A function that returns no borrow into the
elements of such a list, also through the functions it calls, is fine (`c := cnt(gp)` where `cnt` returns `&t.n`). A call marks only the outer lists that its `scope` argument lends, so a local or a loop cannot keep what a
`scope` function returns from a list inside an element of such a list (`fn (scope &H) fst() -> scope &It: return
&self.es[0].items[0]`, `a[0].kids.span()`, a list in a vector field `&self.vs[0][0]` or in a map value
`&self.m['a'][0]`): `v := h.fst()` is the error
'`h.fst()` can borrow into a list inside an element of a list or a vector that `fst` is lent, which the call does not
mark, ...'. So is a loop or a `switch` over the result (`for h.fst().ns |&v|`, `switch h.fst():`). A loop over a span
that the call returns marks the buffer that the span points into, so it is refused only when the owner of that buffer
is inside an element too (`self.es[0].items[0].ns.span()`, not `self.rows[0].span()`). A `str` in the argument holds no
such list, and a trait method follows every type that implements it. Through another `scope` call that returns an
element of a list (`fn (scope &H) e0() -> scope &E: return &self.es[0]`), a list inside that element is inner too:
`return &self.e0().items[0]` makes the function refused where it is kept (an element of a span that such a call returns
of a list it lends, `return &self.all()[0]` of `self.es.span()`, is in that list and is fine), and `v := &it0(h.e0()).ns[0]` is the error
'`it0(h.e0())` is lent a list inside an element that `e0` returns, which no call marks, ...'. Keep what `e0` returns
in a local first (`e := h.e0()`). The function's `return` decides it, also
through another `scope` call that it returns. A call whose result is not kept (`print(h.fst().ns[0])`) is fine, and
`its := h.es[0].items` then `v := &its[0]` is checked.
A call does not follow a borrow that its argument holds in an option or a case, since for another case that pointer
would be any bytes. So a local cannot keep a borrow into a list behind such a borrow that a `scope` function returns
(`fn hodd(scope h &HH) -> scope &D: return h.od.?` for `od ?&D`, then `v := &dd(hodd(&h)).ns[0]`, or a method that
returns `&self.q.?.rows[0][1]`): it is the error '`dd(hodd(&h))` can borrow into a list behind a borrow that an option
or a case holds in what it is lent, which the call does not mark, ...'. A function that borrows through the payload of
its own option parameter (`fn d3(scope p ?P2) -> scope &It: return &p.?.b.its[0]`) takes an option literal made in the
call (`d3(?P2(P2{a: &c, b: &c}))`), not one in a field or a local (`d3(h.op)`), and so does one that returns such a
payload (`fn unw(scope o ?&D) -> scope &D: return o.?`, then `&dd(unw(h.od)).ns[0]`). A payload that owns memory too
counts when it holds a borrow (`h.o.?.d` of `o ?HB` for `HB{d &D, xs []int}`). Take the borrow out into a local first
(`d := h.od.?`, then `v := &dd(d).ns[0]`). In a branch, a `scope` call that can return such a borrow
(`hod(&h) ?else &e` of `return h.od`) is the error '`hod(&h)` in a branch of `hod(&h) ?else &e` can return a borrow
that its argument holds in an option or a case, ...'.
Writing another element of the copy panics too, just as writing another element through the same name is a compile error. A `&&` call panics even when
the method changes nothing that is managed. Resizing (a shared buffer is copied first, so `ys.clear()`, `ys.remove(0)`
and `ys << v` leave the elements of `xs` alone) and replacing the whole variable (`xs = {...}`) free no element and
pass. Reordering (`sort`, `sort_by_key`, `reverse`) passes when a borrow holds all the elements that it moves, or none
of them, since the elements then stay where writes are checked. When a borrow holds only some of them, it panics with
'Cannot change `the order of the elements` while ...': a longer slice that shares the buffer could move a borrowed
element to a slot that the borrow does not mark, where a write would free it:
```cy
all := [][]str{{'a'}, {'b'}, {'c'}}
xs := all
_ = xs.pop()     -- `xs` sees the first two elements of the buffer of `all`
t := &xs[0][0]
all.reverse()    --> panic: Cannot change `the order of the elements` while a local borrows `xs[0][0]`, ...
```
A slice that holds its buffer alone frees or moves its elements when it is replaced (`p.* = {}`) or resized past its
room (`p.* << v`, `clear`, `remove`, `pop`). Through a borrow (`p &&[]T`, `self.items = {}` in a `&&` method) the
compiler does not know what else points into that buffer: the caller can have lent an element of a copy that shares an
outer buffer (`ys := xs`, `show(&ys, &&xs[1])`). So the free itself is checked, and it panics with 'Cannot change `the
elements of a list` while ...' when a local, a loop or a call borrows one of the elements:
```cy
type It:
    s str

fn show(o &[][]It, p &&[]It):
    t := &o.*[1][0].s
    p.* = {}         --> panic: Cannot change `the elements of a list` while a local borrows `o.*[1][0].s`, ...
    print(t.*)
```
A buffer that another value shares stays alive, so replacing or resizing such a slice passes.
A list of plain data inside an element of another list is checked the same way when a local or a loop borrows into it
(`r := &o.*[1][0]` or `for o.*[1] |x|` of `o &[][]int`): releasing or moving its buffer through a borrow
(`p.* = {}`, `p.append(v)` past its room) panics. So does a span of it (`s := o.*[1].span()`,
`for o.*[k + 1].span() |x|`), a borrow that a `scope` function returns from it (`first(&o.*[1])`), an element borrowed
through a local that borrows it (`r := &q.*[0]` of `q := &o.*[1]`) and an element of a vector in it (`&o.*[1][0][1]` of
`[][][2]int`). When the path to it cannot be read again after the statement (`r := &o.*[k + 1][0]`), the mark reads the
borrow that the local holds. Writes of its plain elements are not checked, and the release costs nothing while no
borrow is marked. The same holds through a local borrow of the inner list (`s := q.*.span()`, `&q.xs[0]` of
`q := &o.*[1]`), for a loop over what a `scope` function of the program or a branch expression gives
(`for first(&o.*[1]) |x|`), and for a local that keeps what a `scope` function returns from the outer list it is lent
(`r := first(o)`, also `&pick(o, 1)[0]`, `id(first(o))` or a branch of such calls): the mark then reads the value
that the loop or the local holds. A borrow in a field of a local, in an option local or behind a vector on the way is
followed too (`b.q.span()`, `q.?.span()`, `q.v[0].span()`), and so is a method of a trait object in a loop. The borrows
of such a result kept in a field, an option or a payload are marked too (`W{p: first(o)}`, `find(o, k)` of
`scope ?&int`, only when it holds one), and only those whose type can be an element of an inner list. When the types
cannot tell every inner list (a list in a vector field, in a map, behind a borrow), every borrow of the value is
marked. The function can also be lent an element of a list (`vf(&hs.*[0])`, `vf(h)` of `h := &hs.*[0]`, an element of
a span), whose plain lists are then inner lists. One that the mark cannot read (in the elements of a vector) is an
error ('`t` keeps what `first` returns, which can point into a list inside an element of a list that it is lent, in
a value whose borrows cannot be marked. ...'). A borrow of a trait object that can point there (`one(o)` of
`&o.*[1][0]` as `&Dyn[Sh]` for `o &[][]Sq`, also `var d &Dyn[Sh] = onesq(o)`) cannot be marked, since what it points
to is not known, so keeping it is an error ('`d` holds a borrow of a trait object that can point into a list inside
an element of a list that `one` is lent. ...'): keep a borrow of the type itself. A trait object borrow of a type
that no element of an inner list implements is not marked and needs none. Since the marks
read what the local holds, a local can keep what a `scope` call returns from a list inside an element
(`v := h.via()` of `&self.es[0].items[0]`, `idi(&g.g0().ns[0])`), which was an error before.
A local span of a list of managed elements inside an element of another list
(`s := o.*[1].span()` of `o &[][]str`) marks the header of its buffer, so releasing, moving or shrinking the buffer
through a borrow (`p.* = {}`, `p.append(v)`, `p.pop()`, `p.remove(i)`) panics while writes through the span pass. When
the path to the list cannot be read again (`hh.elems()[0].tags.span()`), the span marks its elements instead.
When the element type holds a payload in place (an `enum` with payloads, an option, a result or a trait value, also as
a field, as in `Pair[str, C]`), a
reorder panics while any borrow holds its elements: a borrow capture such as `switch xs[0]: case .s |&x|` points into the
payload of a slot, and another case could move into the slot.

A value that owns no memory is checked the same way when another case would make a borrow into its payload unsafe to
read: an `enum` with payloads, an option or a result whose payload holds a function, a pointer, a borrow or another
case (`case f fn() -> int`, `?fn() -> int`, `?Ptr[T]`). Assigning another case to a local or a field while such a
borrow is alive is a compile error like the assignment of a managed value. Replacing it through a shared borrow
(`p.* = v` for `p &C`, `self.c = v` in a `&` method) is a compile error: 'Cannot replace a value that holds a case
through a shared borrow'. A local cannot take `&&G` of a global that holds one ('Cannot exclusively borrow the global
...'), and a function that assigns the global while a local borrows it panics. A write of an element through another
name panics with 'Cannot change `ys[0]` while a local borrows `xs[0]`, which shares its memory, because
the borrow would point to the payload of another case. ...':
```cy
type C enum:
    case f fn() -> int
    case n int

xs := []C{C.f(one), C.n(1)}
ys := xs
switch xs[0]:
    case .f |&x|:
        ys[0] = C.n(2)    --> panic: Cannot change `ys[0]` while a local borrows `xs[0]`, ...
        print(x.*())
    else: pass
```
A payload of plain data (`?int`, `?float`, `!int`, `?bool`, `?error`, `?symbol`, an `enum` without payloads, a struct
of numbers) is not checked: another case gives a borrow a value of the same size that is safe to read. A value capture
of an element that owns no memory (`for xs |i, x|`) is a copy and marks nothing, so the loop can replace the element
(`xs[i] = none`). A borrow into such an element is marked where it is taken, and the write is checked at runtime.

A span parameter (`cs [&]C`) lends the elements of the caller's slice. A borrow that the function takes into an element
of the span (`switch cs[0]: case .s |&x|`, `t := &cs[0][0]`) marks that element like a borrow into a slice element, so
writing or reordering it through a copy of the slice panics. A `scope` function that returns such a borrow
(`fn pick(scope cs [&]C) -> scope &C`), or any other value made from the elements (a span of an inner slice, an option
of a borrow), marks the elements for the local or the call that takes it. This holds for a span of the elements too
(`ini(id(cs))` for `fn id(scope cs [&]T) -> scope [&]T`, or a local `t := id(cs)` and `t.init(v)`): the compiler
does not see that the function returns the elements themselves, so a write through it panics. Slice with `cs[1..]`
directly to write through the span. A local cannot keep a
borrow into a span that its statement makes ('`cs[0..][0]` keeps a borrow into an element of a span that the statement
makes, ...'): declare the span as a local first. A span local (`s := xs.span()`) or a span given to a call
(`ini(cs[1..])`) that builtin slicing made from the slice marks no element itself, so writes through it (`s.init(v)`, `s.reverse()`) pass while no borrow holds
an element. Replacing managed elements with `Span.set` stays a compile error: a local `[N]T` lends its elements to a
span and to borrows that are not marked. A span of a slice that is itself an element
(`f(xs[0], xs)`) marks that outer element while the call runs: replacing it through `ys[0] = ...` would free the
buffer that the span points into.
A call that borrows one element marks only that element, so a method of an element that sorts its own list
(`h.ps[0].rank(h.ps)` with `all.sort(...)` inside) panics the same way. A write through a `PtrSpan` (`p[0..3][1] = v`
for `p := *ys[0]`) is checked like a write through a `Ptr`. `reverse` moves managed elements and elements with a `@copy` as bytes
and calls no `@copy` or `@deinit`, so a borrow into an element stays valid.

A value capture is marked too, so changing the list that a `for` loop runs over through another name panics, even
when the loop only reads the element:
```cy
global G []Func[fn(int) -> int] = {}

fn run(steps &[]Func[fn(int) -> int]) -> int:
    x := 0
    for steps |step|:
        x = step(x)   -- a step that does `G[0] = ...` panics
    return x
```
With `ys := G` and `run(&ys)`, a step that assigns `G[0]` panics with 'Cannot change `G[0]` while a call or a loop up
the stack borrows `steps`, ...'. The same holds for a loop over a global (`for G |step|`) while another global or a local
that shares the buffer is changed, and for a loop over a list that a `scope` call returns or that a computed index
reaches (`for firstl(&ys) |&it|`, `for rows[k - 1] |&r|`), or over a span of such a list (`for rows[k - 1].span() |r|`,
a span that a trait method returns). A loop over a list in an element of another list (`for xs[0].ns |&v|`) marks
that outer list too, so replacing `xs[0]` through a copy in the body panics, also when the inner elements own nothing.
Change the list after the loop, or loop over a copy of the elements. Because of the
mark, the capture does not take a reference of its own to the element: a loop that only reads, calls or borrows the
element does no reference counting for it.

A borrow argument marks the element that it borrows while the call runs. So does a borrow that a value argument holds:
a literal (`gv(V{r: &xs[0].ns[0]})`), a field read out of one (`gr(V{r: &xs[0].ns[0]}.r)`), a converted one
(`gov(?V(V{..}))`) and a literal receiver (`V{r: &xs[0].ns[0]}.show()`). The function can write the other elements
of a copy (`v[1] = w` in `go(&xs[0][0], xs)`), but not the borrowed one:
```cy
fn go(s &str, v [][]str):
    v[0] = {'c'}   --> panic: Cannot change `v[0]` while a call or a loop up the stack borrows `xs[0][0]`, ...
    print(s)

xs := [][]str{{'a'}, {'b'}}
go(&xs[0][0], xs)
```

When there is no mark, the check of a write is one branch.

A statement that keeps a borrow and changes its index local (`t, i = &rows[i][0], 1`) is a compile error. Change the
index in another statement. So is one that changes the local that the list is reached from (`v, p = &first(p).ns[0],
&c`, also `v, o = &first(o ?else &a).ns[0], none` and `v, h.p = &first(h.p).ns[0], &c`): '`v` keeps a borrow into the
elements of a list that `p` reaches, which the same statement changes, so the list cannot be checked after it.'

A call that gets a borrow into the elements of a slice together with a `&&` borrow (`show(&ys[1][0], &&xs[1])` of
`ys := xs`) is checked before it runs. It panics when the function could free through the `&&` borrow what the other
borrow points to. This check is by element, so `show(&ys[0][0], &&xs[1])` is allowed. It can be by a whole slice when an
index calls a function (`&ys[f()][0]`), when an `if` expression selects the borrow, or when an earlier argument runs
code that could change the list.

A borrow into a list of plain data that a local borrow reaches (`q := &o.*[1]`, then `usr(&q.*[0], p)` or
`usr(head(q), p)`) is marked the same way while the call runs. So is what a `scope` call returns out of an inner list
(`usr(first(o), p)`). The mark is a statement before the call. When a later argument runs code that must stay after
an earlier one (`usr(first(o), p, g())`), that statement would change the order, and the call is the compile error
'`first(o)` can point into a list that another argument of the call can free. ...'. Evaluate the later arguments
first:
```cy
n := g()
usr(first(o), p, n)
```

When the `&&` borrow is of a value that holds the list (`db.put(&rows[i], i + 1)` of `rows := db.rows`), the element is
held while the call runs. The function can write another element (`self.rows[i + 1] = v`). Writing the same element or
another element of the same inner list (`self.grid[0][1] = v` while `grid[0][0]` is held), or borrowing the whole list
with `&&` (`for self.rows |&&r|:`), panics.

A variable of an outer block that an inner block assigns a borrow keeps its marks in a hidden local of its own block.
The compiler adds one when a later statement with a block assigns the variable, so the marks last until the borrow
ends. A variable of an outer block that keeps such a borrow without that hidden local is the compile error '`best`
would keep a borrow into the elements of a list after this block ends, but the list is checked only while the block
runs. Declare a new local in this block for the borrow.' A parameter and a capture (`if o |p|:`) get the hidden
local the same way.

A write to an element of a list that is found through a borrow or a map (`pick(&&h).xs[0] = v`, `m[key][0] += v`) is
checked too. The key, the index and the value are computed first, then the list. A list that cannot be found again
this way is the compile error 'Cannot change an element of `...`: the list cannot be found again to check the change
against the borrows of its copies. Keep the list in a local first (`v := ...`), then change `v[i]`.'

The check does not cover these cases:
- A slice reached through a map key that is not a string literal or a local. `t := &m[f()][0][0]` marks only the
  outer slices.
- A call whose earlier argument is a call that returns a borrow (`show(pick(&&ns), &xs[0][0], xs)`). The later
  borrow argument is then not marked. When the code of the earlier argument is only in an index
  (`show(&&xs[link(&&ys, xs)], &ys[1][0])`), the index is computed first and the later argument is marked.
- A list element changed with `+=` through a map with a key that is a `str` local (`m[key][0] += {...}`).
- A callback that a builtin method calls (`xs.sort(cmp)`) does not mark the elements that it gets.

The result of a `scope` call (`r := first(&rows)` returning `&rows[0][0]`, `for items(&rows) |x|:`) marks elements too.
It marks the elements of the slices that its argument lends, by the types that the result can point into. A slice in an
option or a choice of the argument (`rows ?[][]int` in a struct) is marked while the value holds that case. A slice
inside a vector or a map of the argument (`rows [2][][]int`) is not marked.

Since the mark is by type, a change can panic even when the result points into another list. With `r := t.count()` and
`t.rows` in the same struct, changing an element of a copy of `t.rows` panics while `r` is in use.

The mark is made when the statement ends. A call or a change after the borrow in the same statement
(`p := P{p: &rows[0][0], k: f()}`) is therefore a compile error: compute `f()` in a statement before. The fields of a
literal are computed in the order that the type declares them.

The next example shows two copies that share a buffer until one of them resizes:
```cy
xs := []int{1, 2}
ys := xs
xs.append(3)
print(ys.len())   --> 2
xs[0] = 9
print(ys[0])      --> 1
```
The last `print` shows `1` because `append` already gave `xs` its own buffer. Without the `append`, `ys[0]` would be
`9`.

`clone()` gives a slice its own buffer from the start, so writes and sorts of the copy are not seen through the
original:
```cy
xs := []int{3, 1, 2}
ys := xs.clone()
ys.sort()
print(xs)         --> {3, 1, 2}
```

A slice that holds its buffer alone resizes in place without copying. A loop of `append` or `+=` takes amortized constant
time per element, and so does `xs = xs + v` when `xs` is a local. For a global or through a `&&[]T`, `xs = xs + v`
copies the slice every time.

`ensure_cap(n)` makes room for `n` elements in all (not `n` more), so appends up to that length do not move the elements
again. The length and the elements stay as they were. A slice that shares its buffer gets its own copy, as the first
append would give it. `Array` has the same `ensure_cap(n)` and `cap()`, and `ensure_unused_cap(n)` makes room for
`n` more:
```cy
var merged []int = {}
merged.ensure_cap(left.len() + right.len())
```

`to_slice()` copies the elements of a span or a fixed size array into a new slice that can grow:
```cy
const Words = [_]str{'pear', 'fig'}
words := Words.to_slice()
words += 'kiwi'
print(words)      --> {'pear', 'fig', 'kiwi'}
```

#### Changing a global slice in place.
A global cannot be borrowed exclusively, because a function could reach the global by its name while it also holds a
`&&` borrow of it. The in-place methods still work on a global `Slice` or `Array`, on a field of a global, and on the
target of a pointer. They work by take-and-restore. The arguments are evaluated first. Then the call moves the value out
of the global into a hidden local, and the global holds an empty list while the method runs. The value moves back right
after the call.
```cy
global log []str = {}

fn note(s str):
    log.append(s)       -- in place, no copy of the list
    log += '!'

note('a')
print(log.len())        --> 2
print(log.pop().?)      --> !
```
- The value is not copied, so a loop that grows a global list stays fast.
- An argument is evaluated before the value moves out, so it reads the global as it was. `g.append(g.len())`,
  `g.append(g[0])` and `g.append(next())` with a `next` that reads `g` all work. An argument that leaves the call
  (`g += f()!` when `f` returns an error) leaves the global as it was.
- The place is found after the arguments, like the place of an assignment. When `next` in `R.xs.append(next())`,
  `R.xs << next()` or `R.m[k] = next()` assigns the global `R ^T`, the value goes to the new object.
- An argument that borrows the same global cannot be evaluated first: `g.append(g.span())` is the compile error 'The method
  takes `g` out while it runs, so this argument cannot read `g`. Read it into a local first.' Another field of the same
  global is fine: `st.xs.append(st.ys)`.
- Code that runs inside the method and reads the global by its name sees the empty list. The methods of `Slice` and
  `Array` do not read it, but a `@deinit` of an element type, or the `hash` or `==` of a map key, could. Any change that
  such code makes to the place panics, since the change could be lost: 'Cannot change `g` while a call or a loop up the
  stack borrows it: ...'. For a built-in list or map inside another one (`G[k].clear()`) the panic comes when the method
  returns, and only if the place holds elements then: '... the change would be lost. ...'.
- Only a type with an empty value (`[]T`, `Array[T]`) can be taken.

A global value that owns no memory (an `int`, a struct of numbers) is lent by `&&` without a take: `G.inc()` and
`bump(&&G)` change the global in place. The same holds for a field and a `[N]T` element stored in it (`G.c.inc()`,
`&&G.arr[1]`). A function that holds the borrow and changes the global by its name changes the same memory.

A global value that owns memory (a `str`, a list, a struct with such a field) cannot be borrowed exclusively, because an
assignment to the global would free what the borrow points into. `H.set('b')` is the compile error 'Cannot exclusively
borrow the global `H`. A function could reach it by its name while it holds the borrow, and an assignment to it frees
the memory that `N` owns. Copy it into a local and assign it back: `g := H`, change `g`, `H = g`.'

A `^[]T` reference does not turn into the `&&` borrow of an in-place method by itself, since other references may share
the list. Call the method on the target: `rows.*.append('a')`. `rows.append('a')` is a compile error that names this form.

When no local holds a reference (a captured `acc ^T` in a lambda or a global `G ^T`), its target is borrowed through a copy of the reference that the call holds. So `acc.*.add(x)` and `G.*.add(x)` work, and a method that assigns `G` while it runs does not free the target that it changes.

An index or a length that is out of range panics. This holds for `Array`, `Slice`, spans and `Buffer`:
- `remove` and `insert` need a valid index.
- The start and the end of a slice expression cannot be negative.
- A negative or too large length (`[]int(n, 0)`, `size_up`) panics with `Invalid allocation length`.

`str.repeat` panics with 'Invalid argument.' when the result would be longer than 4 GiB.

An `Array` changes in place. `a << v` and `a += v` both append, as for a slice. `pop` removes the last element and
returns it, or `none` when the array is empty:
```cy
a := Array[str]{'x'}
a += 'y'
print(a.pop().?)       --> y
print(a.len())         --> 1
```
`[]T` has the same `pop`:
```cy
xs := []int{1, 2}
print(xs.pop().?)      --> 2
print(xs.len())        --> 1
```

### Spans.
A span `[&]T` is a view of a run of elements that lie next to each other in memory. It holds where the run starts and how many elements it has. It does not own the elements. They belong to a slice, an `Array`, a vector `[N]T` or a part of one of them, and the span borrows them:
```cy
nums := []int{1, 2, 3, 4}
s := nums.span()
print(s.len())              --> 4
s[0] = 100
print(nums)                 --> {100, 2, 3, 4}
```

A span lets one function take elements from any of these without copying them. Only the start and the length are passed:
```cy
fn total(xs [&]int) -> int:
    sum := 0
    for xs |x|:
        sum += x
    return sum

print(total(nums))          --> 109
print(total(nums[1..3]))    --> 5
print(total(Array[int]{10, 20}))    --> 30
print(total([3]int{5, 5, 5}))       --> 15
```

What a span can do follows from it being a view:
- It reads its elements, and writes those that are not managed (`int`, `float`, `byte`, a struct of them) in place. The owner sees the change.
- It cannot grow or shrink. A span has no `append`: 'Cannot find the symbol `append` in `[&]int`.' A function that resizes takes the slice itself as `&&[]T`.
- It is a borrow. It cannot outlive its owner. The owner cannot be resized while the span is alive, since that would move the elements that the span points to: 'This needs exclusive access to `nums`, but another borrow of it is alive.' A function that returns a span marks it `scope` (see [Scope borrows](#scope-borrows)).
- A literal `[&]int{1, 2}` declared as a local (`s := [&]int{1, 2}`) keeps its elements for the rest of the block. Anywhere else the elements live until the end of the statement. So a literal in a field (`H{c: {1, 2}}` for `c [&]int`) or passed to a function that returns a `scope` span cannot be kept in a local: 'Cannot assign to local `h` a value that has a shorter lifetime.' Declare the literal as a local first, or use a slice.
- The elements of a literal in a branch of an `if` expression, or in the default of `?else` and `!else`, end with the branch. So such a literal cannot be the value of the branch, even within one statement: `total(if (c) {1, 2} else {3})` is 'The value of a branch cannot borrow from a temporary value of the branch. Keep the value in a local before the expression.'
- A literal cannot be assigned from an inner block to a variable of an outer one (`h = {1, 2}` in a loop). The elements of a literal that is kept in a local cannot borrow a temporary (`[&][&]int{{1, 2}}`).
- `s[i..j]` is a span of a part of it, and `to_slice()` copies the elements into a new slice that the program owns and can grow.
- `print(s)` and `'%{s}'` show its elements like a slice, `{100, 2, 3, 4}`. `str(s)` is a compile error like `str(nums)`. Interpolate it instead.

| | `[]T` slice | `[&]T` span |
| --- | --- | --- |
| Elements | owns them | points to those of another value |
| Resize | `append`, `remove` | no |
| Keep | in a field, a global, a return value | only while its owner lives |
| Use for | storing data | lending elements to a function |

### Passing a slice to a function.
A function takes a slice in one of five forms. Pick the one that says what the function does with it:

| Parameter | Call | The function can |
| --- | --- | --- |
| `xs [&]T` | `f(nums)` | read the elements, and write those that are not managed (`int`, `float`, a struct of them). Any run of elements is taken: a slice, a part of one (`nums[1..]`), an `Array`, a `[N]T`, a literal `[&]int{1, 2}`. |
| `xs [&const]T` | `f(nums)` | read the elements only. It takes all that `[&]T` takes, a `[&]T` itself, and the bytes of a string (`s.span()`). |
| `xs &[]T` | `f(&nums)` | the same as `[&]T`, and use what the slice itself has, such as `len()` and its `&` methods. |
| `xs &&[]T` | `f(&&nums)` | change the slice: grow or shrink it (`append`, `remove`), replace managed elements (`str`, `[]T`, a struct with one), call its `&&` methods. |
| `xs []T` | `f(nums)` | keep it: store it or return it. |

```cy
-- Reads the elements, and writes them in place (`int` is not managed).
fn scale(xs [&]int, k int):
    for 0..xs.len() |i|:
        xs[i] *= k

-- Reads the slice itself.
fn describe(names &[]str) -> str:
    return '%{names.len()} names, first %{names[0]}'

-- Replaces a managed element and grows the slice.
fn add_guest(names &&[]str):
    names[0] = names[0].upper()
    names.append('guest')

nums := []int{3, 1, 2}
scale(nums, 10)
print(nums)                    --> {30, 10, 20}
scale(nums[1..], 2)
print(nums)                    --> {30, 20, 40}

names := []str{'ann', 'bob'}
print(describe(&names))        --> 2 names, first ann
add_guest(&&names)
print(names)                   --> {'ANN', 'bob', 'guest'}
```

A `[]T`, an `Array[T]` or a `[N]T` passed to a `[&]T` parameter is lent as a span of its elements, as if by `nums.span()`. The elements are not copied, and the caller keeps the value. A generic `[&]%T` binds `T` from the element type (`first(nums)` with `fn first(xs [&]%T) -> T`).

The span is a borrow, so passing `&&nums` in the same call is a compile error. A temporary (`f(load())`) lives until the call returns, so a span of it cannot be kept after the statement. A parameter that takes the value (`sink`) gets no span.

Among overloads, one that the argument matches without a span is picked first: `xs += xs` copies the elements of `xs` (the `AsSpan[T]` overload) rather than lending a span of `xs` beside `&&xs`.

A `[&const]T` (`ConstSpan[T]`) is a span that can only be read, like Zig's `[]const T` and Rust's `&[T]`. A `[]T`, an
`Array[T]`, a `[N]T`, a `[&]T` and a literal are lent as one where one is expected. So a function that only reads takes
`[&const]T` and gets any of them. The standard functions that read bytes do this (`str.is_utf8`, `hash.sha256`,
`File.write`, `xs += ys`).

A `[&const]T` reads like a `[&]T`: indexing gives a copy of the element, and it has `len`, slicing, `for`, `==`,
`contains`, `index`, `join`, `max`, `min`, `starts_with`, `ends_with` and `to_slice`. Writing an element is a compile
error, and so is lending it where a `[&]T` is expected:
```cy
fn w(d [&const]int):
    d[0] = 9   --> CompileError: Cannot write an element of `[&const]int`, a read-only span. Take `[&]T` to write the elements.
```
`s.span()` of a string gives a `[&const]byte` of its bytes, because a string is immutable and other strings can share
the bytes (a literal, a key of a map). `ptr()` gives a raw pointer for a C function that reads the bytes. Writing
through it is undefined behavior.

Indexing gives a copy. So an element that cannot be copied (`[&const]Array[int]`) cannot be read by index yet, and a `&`
method called on an element (`c[0].bump()`) changes the copy.

`xs.const_span()` lends a `[&]T` as a `[&const]T` explicitly. The implicit conversion happens for arguments only: write
`xs.const_span()` for a local, a field or a return value.

`[&]T` and `&[]T` are shared borrows. A managed element cannot be replaced through them, and a `&&` method cannot be called on one. Either would free or move what another borrow can point into. The error names the form to use:
```cy
fn rename(names [&]str):
    names[0] = 'z'    --> CompileError: Cannot replace a managed value through a span `[&]T`, which is a shared borrow of its elements. Take the slice as `&&[]T`.
```
The same holds for a span that a call returns (`G.es.span()[0] = e`, `h.elems()[0] = e`).

A `[]T` parameter is a copy, and a copy of a slice shares the elements until one of them is resized (see [Sub-slices](#sub-slices)). The caller sees it when the function writes an element of the parameter in place (`xs[0] = 9`, `xs.sort(...)`). Growing the parameter (`append`) gives it its own elements first.

A function that does not resize the slice or replace a managed element takes `[&]T`, and one that does says so with `&&[]T`. `[&]T` is not read-only: it writes in place the elements that are not managed and hold no case that a borrow could point into (see the payload rules above). Replacing such an element (`cs[0] = C.n(1)` for a choice with a function payload) needs `&&[]T` too.

## Maps.
A `Map` type is a dynamic data structure that stores key value pairs in a lookup table governed by hashing functions (key hash and equality functions).
`Map` provides default hashing functions while `HashMap` requires custom hash functions.

The default functions accept these key types:
- `str`, integers (`Int` and `Raw` of any width), `float`, `f32`, `bool`, `symbol`, `error` and enums
- `Object` and references (`^T`, hashed by address)
- structs of those types

A slice key is a compile error, since its `==` compares elements that can change. Any other key type is a compile error too.

The hash of a struct key mixes the hashes of its fields, as `==` compares them. A struct that declares its own `==` also declares `fn (&T) hash() -> int`, which the map then uses. With `==` alone the key is a compile error, since two equal keys could hash apart.

The `hash`, `==`, `@copy` and `@deinit` of a key or an element cannot `suspend` or `await` in a fiber while a list, a map, a `Set` or a `Heap` runs them (`remove`, `clear`, `append`, `+=`, `push`, a map lookup): 'Cannot suspend while a list or a map runs the `hash`, `==`, `@copy` or `@deinit` of an element, or while `spawn` or `await` runs a `@send`.' A fiber cancelled there would leave the collection half changed. A `@deinit` that runs when a local goes out of scope can still suspend. Likewise, a method that changes an element of a global in place (`GL[k].append(v)` with an `@index_addr` of the program) finds the place again after the call to put the value back, and the `@index_addr` cannot suspend there: 'Cannot suspend while a call finds the place of a global again to put its value back.' A fiber that they start and resume themselves can suspend, and a wait of a standard module (`time.sleep`, `os.cmd`) blocks the thread there, as in a host call.
```cy
type Pt(x int, y int)
seen := Map[Pt, str]{}
seen[Pt{1, 2}] = 'start'
print(seen.contains(Pt{1, 2}))   --> true
```

Maps are constructed with the initializer expression:
```cy
map := Map[str, int]{a: 123, b: 234}
```

The initializer literal can infer the target map type:
```cy
var map Map[str, int] = {a: 123, b: 234}
```

A key is written `key: value`, not `key=value`. A name as a key is a string (`{a: 1}` has the key `'a'`). A string key is single-quoted: `{"a": 1}` is the parse error 'Expected a key. ...'. A key in parentheses is an expression:
```cy
k := 'name'
map := Map[str, int]{(k): 1, (k + '2'): 2, 'my key': 3}
ids := Map[int, str]{1: 'one', (1 + 1): 'two'}
```

A map literal needs a target type. `{a: 1}` alone is a compile error.

### Map operations.
Here are some common map operations:
```cy
map := Map[int, int]{}

-- Set a key value pair.
map[123] = 234

-- Lookup value by key.
print(map[123])     --> 234

-- Get the size of the map.
print(map.size())   --> 1

-- The keys and the values, in the same order.
print(map.keys())   --> {123}
print(map.values()) --> {234}

-- Remove an entry by key.
map.remove(123)

-- Iterating a map.
for map |entry|:
    print('%{entry.key} -> %{entry.value}')
```

### Changing a value in place.
`m[k]` reads a copy of the value (`v := m[k]`). Where the value is changed, `m[k]` is the value inside the map: a method call on it, an assignment to a field of it and a compound assignment change the map. The key must be in the map. Otherwise it is `panic: The map does not have this key.`:
```cy
type Stock:
    count int

lists := Map[str, []int]{a: {1}}
lists['a'].append(2)
print(lists['a'])         --> {1, 2}

stock := Map[str, Stock]{pen: {count: 3}}
stock['pen'].count -= 1
print(stock['pen'].count) --> 2

totals := Map[str, int]{a: 1}
totals['a'] += 10
print(totals['a'])        --> 11
```

`get_or_put(key, val)` puts `val` when `key` is not in the map, and returns an exclusive borrow `&&V` of the value inside the map. You can count and group with it in one lookup:
```cy
counts := Map[str, int]{}
for 'to be or not to be'.split(' ') |w|:
    counts.get_or_put(w, 0).* += 1
print(counts['be'])       --> 2

groups := Map[int, []str]{}
for {'ox', 'cat', 'dog', 'emu'} |name|:
    groups.get_or_put(name.len(), {}).append(name)
print(groups[3])          --> {'cat', 'dog', 'emu'}
```

The methods that change a map (`m[k] = v`, `set`, `remove`, `try_remove`, `clear`) take it as `&&Map`. A `&Map` can still change a value that owns no memory in place (`m[k] += 1` for an `int`), as an `&Array` can (`a[0] = 5`), since the map keeps its shape.

Because those methods take `&&Map`, a map cannot change while a borrow of its value lives. The change could move or free the value: 'This needs exclusive access to `m`, but another borrow of it is alive.'
```cy
m := Map[str, int]{a: 1}
r := &m['a']
m['b'] = 2
print(r.*)
--> error: This needs exclusive access to `m`, but another borrow of it is alive.
```
A function that changes a map takes it as `&&Map`. A map behind a reference `^Map` changes through `.*`, as an `^Array` does:
```cy
fn tally(counts &&Map[str, int], word str):
    counts.get_or_put(word, 0).* += 1

shared := ^Map[str, int]{}
shared.*['a'] = 1
tally(&&shared.*, 'a')
print(shared['a'])        --> 2
```

The key is evaluated first, in the order of the source. The place of the value is found after the arguments and after the right side of `+=`. So a call there can add to the same map: the statement reads the value, the call adds to the map, and the result goes to the key where it is now. A call that removes the key makes it `panic: The map does not have this key.`. A list (`xs[i].append(f())`) works the same:
```cy
fn add_more(m &&Map[str, int]) -> int:
    for 0..100 |i|:
        m['k%{i}'] = i
    return 1

m := Map[str, int]{a: 1}
m['a'] += add_more(&&m)
print(m['a'])             --> 2
```

An `@index_addr` of the program finds its place at the same point, so its code runs after the arguments. A method of the element, `+` of a `str` included, finds it after its arguments too. `+=` finds the place twice: to read the value after the right side, and to write the result:
```cy
type Box:
    v [1]str

fn (scope &Box) @index_addr(i int) -> scope &str:
    print('find')
    return &self.v[0]

fn mk(n int) -> str:
    print('mk')
    return 'x%{n}'

b := Box{v: {'a'}}
x := b[0] + mk(1)   -- mk, find
b[0] += mk(2)       -- mk, find, find
print(b.v[0])       --> ax2
```

A global map or list changes in place in the same ways (`G[k] += 1`, `G[k].append(v)`, `G.get_or_put(k, {}).append(v)`). A borrow of a value inside it cannot be kept in a local, though. Any function can change the global by its name and move the value, so the borrow is used in the statement that takes it.

An argument of a call on `G.get_or_put(...)` that runs a function of the program (not a builtin method such as `k.concat('!')` or `G.size()`) is read into a local first:
```cy
global G Map[str, []int] = {}

fn next_id() -> int:
    return G.size()

fn add(k str, v int):
    G.get_or_put(k, {}).append(v)
    n := next_id()
    G.get_or_put('ids', {}).append(n)
    r := &G[k]
    --> error: `&G[k]` borrows into a list or a map that a global holds, but a call can change the global and move what the borrow points to. Use the borrow in the statement that takes it (`G[k] += v`, `G.get_or_put(k, v).* += 1`), or copy the value.
```

A local cannot keep any of these borrows either:
- A borrow that a `scope` method of a global struct returns (`r := G.fst()`), an element of a span it returns (`r := &G.items()[0]`), or such a borrow converted to an option (`o := ?&str(G.fst())`).
- Such a borrow as a branch value of an `if` or `switch` expression or of `?else` (`r := if (c) &G.xs[0] else &d`), or in a struct literal (`w := W{p: G.fst()}`).
- The capture of an `if` or `while` unwrap whose payload is such a borrow (`if ?&str(&G.xs[0]) |v|:`). A copy such as `if G.m.get(k) |v|:` is fine.

A function of the program gets such a borrow only as the place itself, `take(&G.xs[0])`, which is checked while the call runs. A branch value or the result of a call on the global is a compile error there (`take(if (c) &G.xs[0] else &G.xs[1])`, `take(G.get_or_put(k, v))`).

A loop over such a borrow (`for M['a'].span() |x|:`) marks the global while it runs, so a change of the global in the body panics. A loop over a branch value that borrows such a place (`for (if (c) &G.xs else &G.xs) |&x|:`) marks it the same way. A loop over the result of `G.get_or_put(k, v)` is a compile error.

A local that borrows a global that manages memory (`g := &G`, `xs := &G.xs`) marks the global the same way until the last use of the local. A change of `G` before then is the panic 'Cannot change `G.xs` while a local borrows `G`, ...', even when the local only reads (`cfg := &Config`, then `Config.name = v`). This also holds when the borrow comes through:
- a branch value (`g := if (c) &G else &G`, `o ?else &G`)
- a multiple declaration (`g, n := &G, 1`)
- a call that writes it through a `&&` parameter (`setp(&&w, &G)`)

A lambda cannot capture such a local: the mark ends with the last use of the local, and the lambda can run after it. A function cannot write such a borrow into a borrow parameter itself (`out.p = &G` of `out &&W`), as it cannot return one: '`out` would keep a borrow of a global that manages memory for the caller, but the caller cannot check it. Take the borrow as an argument (`set(&&w, &G)`) instead.'

A map is `NoCopy`, so a loop over a list of maps borrows each one: `for maps |&m|:`. `for maps |m|:` is the compile error '`Map[str, int]` cannot be copied into `m` (`NoCopy`). Borrow each element instead: write `&m` in the capture.'

`==` compares the entries. Two maps are equal when they have the same keys, each mapped to an equal value, in any order. `!=` is its negation. The values compare with their own `==`, so a value type without `==` is a compile error where maps are compared. A `HashMap` looks up the keys of one map in the other with its `EQ` function.
```cy
a := Map[str, int]{a: 1, b: 2}
print(a == Map[str, int]{b: 2, a: 1})   --> true
```

## Sets.
A `Set` holds distinct values, like Python's `set` and Rust's `HashSet`. `add` puts a value in, and a value that is already there stays once. `contains` tells whether a value is in the set. The values are kept as the keys of a `Map`, so a set takes the same types as map keys:
```cy
seen := Set[str]{}
for {'apple', 'pear', 'apple', 'fig'} |w|:
    if seen.contains(w):
        print('again: %{w}')            --> again: apple
    seen.add(w)
print(seen.size())                      --> 3
```

`Set[T]{...}` makes a set of the values given. `remove(x)` takes out a value that must be there, and `try_remove(x)` returns whether it was. `for s |x|:` goes through the values in no set order, `to_slice()` gives them as a slice, and `print` shows them as `{1, 2}`. `==` is true when both sets have the same values:
```cy
primes := Set[int]{2, 3, 5, 7}
print(primes.contains(4))               --> false
var sorted []int = primes.to_slice()
sorted.sort()
print(sorted)                           --> {2, 3, 5, 7}
```

Like a map, a set is `NoCopy`: a function takes `&Set[T]` to read it and `&&Set[T]` to change it.

These methods make a new set and leave both sets as they were, like Python's `|`, `&`, `-` and `^` and JavaScript's methods of the same names:
- `a.union(&b)`
- `a.intersection(&b)`
- `a.difference(&b)`: the values of `a` that are not in `b`
- `a.symmetric_difference(&b)`: the values in one but not in both

`is_subset`, `is_superset` and `is_disjoint` compare two sets:
```cy
installed := Set[str]{'git', 'curl', 'jq'}
needed := Set[str]{'git', 'jq', 'zig'}
print(needed.difference(&installed))    --> {'zig'}
print(needed.intersection(&installed).size())   --> 2
print(Set[str]{'git'}.is_subset(&installed))     --> true
```

## Heaps.
A `Heap` is a priority queue. `pop` takes out the least element, by the `<` of the element type, and `peek` returns the least element without taking it out. `push` and `pop` take O(log n) time. `pop` and `peek` return `none` when the heap is empty, so `while h.pop() |x|:` takes the elements out in order:
```cy
h := Heap[int]{5, 1, 4}
h.push(2)
print(h.len())       --> 4
print(h.peek())      --> 1
while h.pop() |x|:
    print(x)         --> 1, 2, 4, 5
```

A heap built with elements in its initializer is arranged in O(n) time, less than pushing them one by one.

A struct gets an order from a `<` operator, which can compare one field. Dijkstra's shortest paths take the nearest place that is not settled yet:
```cy
type Step:
    dist  int
    place str

fn (&Step) `<`(o &Step) -> bool:
    return self.dist < o.dist

queue := Heap[Step]{{dist: 7, place: 'Brook'}, {dist: 9, place: 'Corley'}}
queue.push({dist: 2, place: 'Ashby'})
print(queue.pop().?.place)   --> Ashby
```
For the greatest element first, declare a `<` that compares the other way (`self.dist > o.dist`), or push negated numbers. Elements that are equal come out in no set order. To keep the order they went in, add a counter to the element and compare it when the rest is equal.

The elements must be copyable and have `<`. Otherwise making the heap is a compile error: '`Heap` orders its elements with `<`, and `Q` has none. Declare ``fn (&Q) `<`(o &Q) -> bool``.' A `Heap` is `NoCopy`, like an `Array`.

## Implicit casts.
Closely related types are implicitly cast to fit the target type:
```cy
var f float = 1.23
var i int = 123

-- Implicit cast from `int` to `float`.
f = i
```

Implicit casts avoid lossy conversions (with the exception of int to float), and they never produce runtime errors.

The two operands of an [arithmetic operator](#arithmetic-operators) or a comparison use the casts between the number types in either direction. The right operand converts to the type of the left one. When it cannot, the left one converts to the type of the right one.

The following implicit casts are supported:

| Source | Target | Behavior |
| --- | --- | --- |
| `Int[W]` | `Raw[W]` | reinterpret |
| `Int[X]` | `Raw[W] where X < W` | zero extension |
| `Raw[X]` | `Raw[W] where X < W` | zero extension |
| `Raw[W]` | `Int[W]` | reinterpret |
| `Raw[X]` | `Int[W] where X < W` | zero extension |
| `Int[X]` | `Int[W] where X < W` | sign extension |
| `Int[X]` | `Float[W]` | conversion |
| `Raw[X]` | `Float[W]` | conversion |
| `f32` | `f64` | conversion |
| `T` | `?T` | wrap |
| `T` | `!T` | wrap |
| `error` | `!T` | wrap |
| `T` | `!?T` | wrap |
| `^T` | `&T` | reinterpret |
| `FuncPtr[Sig]` | `Func[Sig]` | wrap |
| `&S` | `&Dyn[T] where S implements T` | wrap |
| `^S` | `^Dyn[T] where S implements T` | wrap |
| `Ptr[T]` | `Ptr[void]` | reinterpret |
| `&T` | `Ptr[void]` | reinterpret |
| `Ptr[void]` | `Ptr[T]` | reinterpret |
| `&[N]T` | `Ptr[T]` | reinterpret |
| `&[..N]T` | `Ptr[T]` | reinterpret |
| `Ptr[Int[W]]` | `Ptr[Raw[W]]` | reinterpret |
| `Ptr[Raw[W]]` | `Ptr[Int[W]]` | reinterpret |
| `&T` | `Ptr[T]` | reinterpret |
| `&Int[W]` | `Ptr[Raw[W]]` | reinterpret |
| `&Raw[W]` | `Ptr[Int[W]]` | reinterpret |

A `^T` that a call returns, cast to `&T` (`read(make())` for `n &T`), is released when the statement ends, like
`&make().*`. A local cannot keep that borrow: `var r &T = make()` is 'Cannot assign to local `r` a value that has a
shorter lifetime.' Keep the reference in a local first (`m := make()`).

In a branch (`read(if (c) m else make())`) the reference is released when the branch ends: 'The value of a branch cannot
borrow from a temporary value of the branch. Keep the value in a local before the expression.'

## Type casts.
The `as` operator casts a value to a supported target type:
```cy
var i int = 127
var small i8 = 0

-- Success.
small = as[i8] i
```

Some casts can fail at runtime. For example, a bigger integer can only be cast to a smaller integer if its value fits the bounds of the smaller integer:
```cy
var i int = 10000
var small i8 = 0

-- panic: The conversion to `...` would lose data.
small = as[i8] i
```

When the target type can be inferred, it can be omitted from the `as` operator:
```cy
small = as i
```

Type casting supports all [implicit casts](#implicit-casts) in addition to the following:

| Source | Target | Behavior |
| --- | --- | --- |
| `Ptr[S]` | `Ptr[T]` | reinterpret |
| `i64`, `r64` | `Ptr[T]` | reinterpret |
| `Int[W]`, `Raw[W]` | `Ptr[T] where W < 64` | zero extension |
| `Ptr[T]` | `&T` | reinterpret |
| `Ptr[T]` | `^T` | reinterpret |
| `FuncPtr[Sig2]` | `FuncPtr[Sig] where #[extern] Sig, Sig2` | reinterpret |
| `Ptr[T]` | `i64` | reinterpret |
| `^T` | `i64` | reinterpret |
| `T` | `i64 where T is enum` | reinterpret |
| `Int[X]` | `Int[W] where X > W` | runtime check, convert |
| `Float[X]` | `Int[W]` | runtime check, convert |
| `Ptr[T]` | `r64` | reinterpret |
| `^T` | `r64` | reinterpret |
| `T` | `r64 where T is enum` | reinterpret |
| `Int[X]` | `Raw[W] where X > W` | runtime check, convert |
| `Float[X]` | `Raw[W]` | runtime check, convert |
| `f64` | `f32` | convert |
| `^Dyn[S]` | `^T where T implements S` | runtime check, unwrap |

# Custom types.
<table><tr>
<td valign="top">

* [Structs.](#structs)
  * [Initialize struct.](#initialize-struct)
  * [Default field values.](#default-field-values)
  * [Field visibility.](#field-visibility)
  * [Circular references.](#circular-references)
  * [Type embedding.](#type-embedding)
* [`@init`.](#@init)
* [`@init_sequence`.](#@init_sequence)
* [`@init_record`.](#@init_record)
* [Methods.](#methods)
  * [Choosing a receiver.](#choosing-a-receiver)
  * [Operator methods.](#operator-methods)
  * [Special methods.](#special-methods)
* [Tuples.](#tuples)
* [Type namespace.](#type-namespace)
* [Type aliases.](#type-aliases)
</td><td valign="top">

* [Enums.](#enums)
  * [Enum `switch`.](#enum-switch)
* [Choices.](#choices)
  * [Initialize choice.](#initialize-choice)
  * [Choice `switch`.](#choice-switch)
  * [Unwrap choice.](#unwrap-choice)
* [Traits.](#traits)
  * [Receivers of trait methods.](#receivers-of-trait-methods)
  * [Dynamic dispatch.](#dynamic-dispatch)
* [Type evaluation.](#type-evaluation)
* [Type templates.](#type-templates)
  * [`const` template parameter.](#const-template-parameter)
  * [Template specialization.](#template-specialization)
</td>
</tr></table>

[^top](#table-of-contents)

## Structs.
A struct type contains typed fields.

Struct types are declared with `type` followed by an optional `struct` keyword. The following two declarations are equivalent:
```cy
type Vec2 struct:
    x float
    y float

type Vec2:
    x float
    y float
```

Field names are unique in a type. Declaring a second field with the same name is a compile error.

### Initialize struct.
Structs are constructed from an initializer expression:
```cy
v := Vec2{x: 30, y: 40}
print(v.x)      --> 30.0
```

An initializer literal can infer the target struct type:
```cy
var v Vec2 = {x: 30, y: 40}
```

Every entry of a struct initializer is a `name = value` pair. An entry without a field name is a compile error:
```cy
v := Vec2{x: 30, 40}
--> error: Expected a key and a value.
```

Structs are copyable by default, unless a child member is not:
```cy
v := Vec2{x: 30, y: 40}
w := v
v.x = 100
print(w.x)     --> 30.0
print(v.x)     --> 100.0
```

A field is assigned in a place: a variable, a field or an element of one, or a value behind a reference. A field of a temporary value, such as the struct that a call returns, is not a place, since the write would be lost with the value. So `mk().x = 1`, `mk().x += 1` and `mk().inner.x = 1` are the compile error 'Cannot assign to a field of a temporary value. Assign the value to a variable first.' For an element of an array in a temporary value (`mk().v[1] = 5` for `v [3]int`), the error is 'Cannot assign to an element of a temporary value. Assign the value to a variable first.' This holds for a temporary of a type with a `@deinit` or with members that own memory too, for the payload of a choice or an element of a vector in a temporary (`mk().!one.n = 3`, `mk_pair()[0].n = 3`) and for a [moved member](#moving) (`(move w.a).n = 3`).

Through a reference the write stays, so `get_ref().x = 1` is valid for a `^Vec2` or a `&&Vec2` result.

### Default field values.
Struct initialization requires all fields to be specified, unless a default value was declared. A default field value is an expression that is evaluated for each initializer that leaves the field out:
```cy
type Vec2:
    x float = 0
    y float = 0

v := Vec2{}
print(v.x)       --> 0.0
print(v.y)       --> 0.0
```

The names in a default value are looked up where the type is declared: in its module, including private declarations, and among its template parameters (`v T = T(3)`). The locals of the code that writes the initializer are not visible to the default value, so a local `K` does not change the default `x int = K`.

A default value is owned like a value written in the initializer. A default that reads a global or another place copies it. A default that reads a `NoCopy` value from a place is a compile error at the default: 'Cannot copy `Array[int]`: the type implements `NoCopy`.'

`meta.has_field_default(T, name)` tells whether a field has a default value, and `meta.field_default(T, name)` evaluates it.

Unlike the fields of a `struct`, the fields of a `cstruct` can default to their [zero values](#zero-values).

### Field visibility.
Fields have public visibility by default. A field declared with a `-` prefix can only be accessed within the same module, although metaprogramming can get around this constraint:
```cy
type Info:
    a       int
    -b      int
    -secret str
```
The module is the file that declares the type. From another module, reading, assigning or initializing a private field is a compile error: `Cannot access the private field `b` in `Info`.` This includes:
- An initializer that names the field (`Info{a: 1, b: 2}`).
- A tuple that is initialized by position (`Email{'a@b.c'}` for `type Email(-v str)`).
- An access through a borrow or pointer.

When other modules need to initialize a type, give its private fields a default value, or make the value in a function of the type's module (`Email.parse(s)`). Such a function can check the value first. A `persist_main` session (the REPL) counts as one module.

### Circular references.
Field declarations may have circular type references if the struct can be initialized:
```cy
type Node:
    val  int
    next ?^Node

n := Node{val: 123, next: none}
```
In the above example, `next` has the optional reference type `?^Node`, so it can be initialized to `none` when you create a new `Node` instance.

The following `Node` type reports an error because it cannot be initialized:
```cy
type Node:
    val  int
    next Node     --> CompileError. Circular reference.
```

### Type embedding.
Type embedding facilitates type composition by using the namespace of a child field's type:

```cy
type Base:
    a int

fn (&Base) double() -> int:
    return self.a * 2

type Container:
    b use Base

c := Container{b: Base{a: 123}}
print(c.a)
--> 123
print(c.double())
--> 246
```

Embedding a type does not declare extra fields or methods in the containing type. It only binds the embedding field to the namespace that the containing type uses to look up members.

If there is a member name conflict, the containing type's member has the higher precedence:

```cy
type Container:
    a int
    b use Base

c := Container{a: 999, b: Base{a: 123}}
print(c.a)
--> 999
print(c.double())
--> 246
```

The members of an embedded type are found through a reference too. An embedded field is assigned like a field of the containing type:
```cy
fn (&Base) set(n int):
    self.a = n

type Box:
    b use Base

fn bump(x &Box):
    x.a += 1        -- `x.b.a += 1`
    x.set(x.a * 2)  -- `x.b.set(...)`
```

A member of a type that `Base` embeds in turn is found too (`x.v` for `x.b.inner.v`). The member that the fewest embedded fields lead to is found, whatever the order of the fields. Two such members at the same depth are an error: '`v` is ambiguous: the embedded fields `b` and `c` both have it. Access it through one of them.'

Only named members are found this way. A nearer method hides a deeper field of the same name, and an `@get` of an embedded type is not used for the containing type. A public member is found through a private embedding field, like in Go.

Since the embedding field is named, it can be used just like any other field:
```cy
print(c.b.a)
--> 123
```

A [tuple](#tuples) field embeds the same way. A single-field tuple then takes the methods of the type it wraps:
```cy
type Name(v use str)

n := Name{'abc'}
print(n.upper())
--> ABC
```

## `@init`.
A type can declare an `@init` function. It is invoked when you call the type as a function:
```cy
type Vec2:
    x float
    y float

fn Vec2::@init(x int, y int) -> Self:
    return Vec2{x: x, y: y}

v := Vec2(1, 2)
```

### `@init_sequence`.
`@init_sequence` overrides the sequence literal `T{_, _, ...}`, which can contain a varying number of elements:
```cy
use meta

type MyArray:
    count int

fn MyArray::@init_sequence(init [&]int) -> Self:
    return meta.init_type(MyArray, {count: init.len()})

arr := MyArray{1, 2, 3}
print(arr.count)    --> 3
```

The elements of the literal are in a temporary span that `@init_sequence` borrows. A type of the program copies what it keeps from the span, and the elements are destructed after the call. So it can keep an element whose type has a `@deinit` only through a `@copy` that makes a value of its own. A builtin list (`[]T`, `Array[T]`) moves the elements of its literal instead, so `@copy` and `@deinit` of an element run once for a value that the literal makes. Its `@init_sequence` called by the program (`Slice[T].@init_sequence(xs.span())`) copies the elements of the span.

### `@init_record`.
`@init_record` overrides the record literal `T{_: _, _: _, ...}`, which can contain a varying number of record pairs:
```cy
use meta

type MyMap:
    count int

fn MyMap::@init_record(init [&]Pair[str, int]) -> Self:
    return meta.init_type(MyMap, {count: init.len()})

map := MyMap{a: 123, b: 234, c: 345}
print(map.count)    --> 3
```

## Methods.
A method is a function that is invoked with a parent value, the receiver.

To declare a method, specify the receiver's type before the function name and the other parameters. Inside the method body, use `self` to reference the receiver's members and to invoke its other methods:
```cy
type Node:
    value int
    next  ?^Node

fn (&Node) inc(n int):
    self.value += n
    self.inc_one()

fn (&Node) inc_one():
    self.value += 1

n := Node{value: 123, next: none}
n.inc(321)    --> 445
```

A method is declared in the module that declares the type. You cannot declare a method for a type that the module imports, or for a name that is not a type:
```cy
use m 'm.cy'
use V = m.V

fn (&V) twice() -> float:
    --> CompileError: Cannot declare `twice` for `V`: `V` belongs to another module. A method or a member of a type is declared in the module that declares the type.
    return self.x * 2
```
The same holds for a function, a constant and a function template of a type (`fn V::make()`, `const V::K = 1`). In a `persist_main` session the evals are one module, so a later eval can declare a method for a type of an earlier one. See [REPL](#repl).

The receiver type can be passed by value, reference, borrow, or pointer:
```cy
-- Pass by value.
fn (Node) inc(n int)

-- Pass by borrow.
fn (&Node) inc(n int)

-- Pass by exclusive borrow.
fn (&&Node) inc(n int)

-- Pass by reference.
fn (^Node) inc(n int)

-- Pass by pointer.
fn (Ptr[Node]) inc(n int)
```
A borrow is the recommended receiver unless there is a good reason not to use one.

An operator or an index method (`` `+` ``, `@index`) cannot take the receiver by pointer, because `p + 1` and `p[i]` are operations of the pointer itself.

The receiver names the type itself. For a template, it names the template with empty brackets (`fn (&Box[]) get() -> T`), and the method is declared for all of its instances. Another type does not take a method:
```cy
fn (&Box[int]) get() -> int:    --> CompileError: Cannot declare `get` for `Box[int]`, a single instance of a template. Declare it for all of them with `Box[]`.
fn (&Dyn[Shape]) twice():       --> CompileError: `twice` cannot be declared for `Dyn[Shape]`. Declare a default method in the trait, or a function that takes a `&Dyn[Shape]`.
fn (&[]int) total() -> int:     --> CompileError: `total` cannot be declared for `[]int`. A method or a member is declared for the name of a type, in the module that declares the type. Declare a function that takes the value instead.
```

A method that takes the receiver by value can be called through a borrow: `p.val()` with `p &P` or `p &&P` passes a copy of `p.*`. A value that cannot be copied (`NoCopy`) is not copied out of the borrow. That call is the error 'The method takes the receiver `R` by value, and it cannot be copied out of the borrow. Declare the receiver as `&R`.'

The same holds for an operator method, such as the `@slice` of a span: `s[1..]` with `s &&[&]int`.

### Choosing a receiver.
Start with a shared borrow `&T`. Change the receiver to an exclusive borrow `&&T` when the method does something that can invalidate another borrow of the value. The rules behind this are in [Exclusive borrows](#exclusive-borrows).

The two borrows differ in what they can invalidate, not in whether they write. There is no read-only borrow: a write that frees nothing, such as `self.n += 1`, is safe while other borrows of the value are alive, so `&T` allows it.

A `&T` receiver can:
- Read every field.
- Assign a field that is not managed (`int`, `float`, `bool`, a struct of those), and an element of a slice field (`self.items[0] = x`).
- Call the methods that take `&T`.

A `&&T` receiver is needed to:
- Append to a field or resize it (`self.items += x`, `self.items.append(x)`, `self.items.clear()`).
- Assign a managed field: a `str`, a slice, a `Map`, a struct that holds one of them, or a field of such a struct (`self.tag.label = 'z'`).
- Call a method that takes `&&T`.

```cy
type Tag:
    label str

type Counter:
    n     int
    name  str
    items []int
    tag   Tag

fn (&Counter) count() -> int:
    return self.items.len() + self.n

fn (&Counter) inc():
    self.n += 1               -- `n` is not managed.
    print(self.count())       -- A `&Counter` method.

fn (&&Counter) add(x int):
    self.items += x           -- Appends.
    self.name = 'added'       -- Replaces a `str`.
    self.tag = Tag{label: 'new'}
    self.inc()                -- A `&&Counter` receiver can call a `&Counter` method.

c := Counter{n: 0, name: 'c', items: {}, tag: Tag{label: 't'}}
c.inc()         --> 1
c.add(5)        --> 3
```

A type of numbers alone takes `&T` in every method, also in one that changes it, such as a running mean by Welford's method:
```cy
type Moments:
    n    int = 0
    mean float = 0.0

fn (&Moments) add(x float):
    self.n += 1
    self.mean += (x - self.mean) / float(self.n)

var m Moments = {}
for {2.0, 4.0, 9.0} |x|:
    m.add(x)
print(m.mean)     --> 5.0
```

A `&T` receiver that does one of these things is a compile error. Each error has its own message:
```cy
fn (&Counter) push(x int):
    self.items += x
    --> error: Cannot borrow exclusively through a shared borrow. Declare the borrow as `&&T`.

fn (&Counter) rename(name str):
    self.name = name
    --> error: Cannot replace a managed value through a shared borrow. Declare the borrow as `&&T`.

fn (&Counter) add_one():
    self.add(1)
    --> error: Expected argument `&&Counter`, found `&Counter`, when calling `fn add(&&Counter, int) -> void`.
```
The first is 'Cannot borrow exclusively through a shared borrow. Declare the borrow as `&&T`.' and the second is 'Cannot replace a managed value through a shared borrow. Declare the borrow as `&&T`.'

A call of a `&&T` method needs exclusive access to the value. No other borrow of the value can be in use:
```cy
c := Counter{n: 0, name: 'c', items: {1}, tag: Tag{label: 't'}}
first := &c.items[0]
c.add(2)
--> error: This needs exclusive access to `c`, but another borrow of it is alive.
print(first.*)
```

A method that implements a [trait](#traits) method takes `&T`. A receiver by value, as `^T` or as `sink T` works only for a template constraint. A `&&T` method does not implement a trait method. See [Receivers of trait methods](#receivers-of-trait-methods).

### Operator methods.
Most operators are implemented as type methods.

The following is a list of operators:

| Operator | Name |
| --- | --- |
| Bitwise not, xor | `~` |
| Minus, Subtract  | `-` |
| Greater | `>` |
| Greater equal | `>=` |
| Less | `<` |
| Less equal | `<=` |
| Equals (also used by `!=`) | `==` |
| Not equals, when `==` does not return `bool` | `!=` |
| Add | `+` |
| Multiply | `*` |
| Divide | `/` |
| Modulus | `%` |
| Power | `**` |
| Bitwise and | `&&` |
| Bitwise or | `||` |
| Bitwise left shift | `<<` |
| Bitwise right shift | `>>` |
| Address of index | `@index_addr` |
| Index | `@index` |
| Set index | `@set_index` |
| Slice | `@slice` |

A prefix operator only has a receiver parameter. An infix operator has a receiver and a parameter for the right operand. Currently, postfix operators cannot be overloaded. Operator characters are not allowed in standard identifiers, so they are wrapped as raw string literals:
```cy
type Vec2:
    x float
    y float

fn (&Vec2) `+`(o Vec2) -> Vec2:
    return {
        x: self.x + o.x,
        y: self.y + o.y,
    }

fn (&Vec2) `-`() -> Vec2:
    return {x: -self.x, y: -self.y}

a := Vec2{x: 1, y: 2}
b := a + Vec2{x: 3, y: 4}
c := -a
```

An operator method only applies when its type is on the left. When the left operand is a number or another type, declare a module-level operator function that takes both operands:
```cy
fn `*`(s float, v Vec2) -> Vec2:
    return {x: s * v.x, y: s * v.y}

d := 2.0 * a
e := 2 * a      -- The literal takes the type of the parameter.
```
A number literal on either side takes the type of the parameter (`c * 2` with `fn `*`(c Cents, f float)`).

`a op b` first looks for a method `op` of the type of `a`. If there is none, it looks for a module-level function `op` in the module that declares the type of `a`, then in the module that declares the type of `b`. So a left operand of a type from another module, such as `str`, finds a function in the module of the right type.

Module-level operator functions work for the arithmetic and bitwise operators (`+ - * / % ** && || ~ << >>`). Such a function takes two parameters, and one of them must be a type declared in the same module. A module cannot add an operator to two types that it does not own, since `a op b` would never find it. Comparison operators (`< <= > >=`) are only methods of the left operand type.

A type that cannot be copied declares its operators with borrows. `a < b` then borrows both operands instead of moving them, and a borrowed operand (`&a < &b`) works too. A comparison operator of such a type must take borrows:
```cy
type Job struct:
    with NoCopy
    id int

fn (&Job) `<`(o &Job) -> bool:
    return self.id < o.id

a := Job{id: 1}
b := Job{id: 2}
print(a < b)        --> true
print(a.id)         --> 1
```

A comparison operator can return a type other than `bool`, such as an element-wise mask. `a != b` is the negation of `a == b`, so when `==` returns another type, the type declares `!=` too, and `a != b` calls that method. Without it, `a != b` is a compile error:
```cy
type Vals:
    d []float

fn (&Vals) `==`(o &Vals) -> []bool:
    var res []bool = {}
    for 0..self.d.len() |i|:
        res += self.d[i] == o.d[i]
    return res

fn (&Vals) `!=`(o &Vals) -> []bool:
    var res []bool = {}
    for 0..self.d.len() |i|:
        res += self.d[i] != o.d[i]
    return res

a := Vals{d: {1.0, 5.0}}
b := Vals{d: {1.0, 2.0}}
print(a == b)       --> {true, false}
print(a != b)       --> {false, true}
```
Without the `!=` method, `a != b` is the error '`!=` negates `==`, which returns `[]bool` here, not `bool`. Declare a `!=` method for the type of the left operand.'

A `!=` method that returns `bool` is an error, since it could disagree with `==`: '`!=` is the negation of `==` when `==` returns `bool`. Declare `!=` only for an `==` that returns another type.'

A type that declares `!=` uses it for every `a != b`, so it declares a `!=` overload for each `==` overload that returns a mask. An `==` overload that returns `bool` is then negated by hand: `!(a == 1)`. A type that cannot be copied declares `!=` with borrows, like the other comparison operators.

Special operators have their own name. This example overloads the `index` operator and the `set index` operator:
```cy
type MyCollection:
    arr []int

fn (&MyCollection) @index(idx int) -> int:
    return self.arr[idx * 2]

fn (&&MyCollection) @set_index(idx int, value int):
    self.arr[idx * 2] = value

a := MyCollection{arr: {1, 2, 3, 4}}
print(a[1])
--> 3
```

The index operators take more than one index:
- `m[r, c]` calls `@index(r, c)`.
- `m[r, c] = v` calls `@set_index(r, c, v)`.
- A place (`&m[r, c]`, `m[r, c] += 1`) calls `@index_addr(r, c)`.

A table, a matrix or a grid then reads like its math. Each index is evaluated once, left to right, including in `m[r, c] += 1`:
```cy
type Grid[T Any]:
    cols  int
    cells []T

fn (scope &Grid[]) @index_addr(r int, c int) -> scope &T:
    return &self.cells[r * self.cols + c]

g := Grid[str]{cols: 2, cells: {'a', 'b', 'c', 'd'}}
g[0, 1] = 'B'
g[1, 1] += '!'
print(g[1, 0])      --> c
print(g.cells)      --> {'a', 'B', 'c', 'd!'}
```

The number of indexes must match the method. `xs[0, 1]` on a slice is the compile error '`[]int` takes 1 index in `[]`, found 2.' A pointer takes one index. Up to 8 indexes fit in one `[]`.

On a slice, an array, a span or a string, a range must be the only index (`a[1..3]`). There, `xs[1..3, 0]` is the compile error 'A range is the only index of a slice: `a[1..3]`, not `a[1..3, 0]`.'

On a user type, a range among several indexes is a `Range` value: `g[0..2, 1]` calls `@index(0..2, 1)`, and the method declares a `Range` parameter for it. Such a range can leave out its start, which is then `0`, or its end, which is then `int.max`. For example, `g[.., 1]` passes `0..int.max`, a whole column.

`r.within(n)` puts an end of `int.max` at `n`, the length that the type knows. It panics like a slice when the range does not fit in `n`:
```cy
type Grid:
    rows int
    cols int
    d    []float

fn (&Grid) @index(r int, c int) -> float:
    return self.d[r*self.cols + c]

fn (&Grid) @index(r Range, c int) -> []float:
    rr := r.within(self.rows)
    var out []float = {}
    for rr.start..rr.end |i|:
        out += self.d[i*self.cols + c]
    return out

fn (&&Grid) @set_index(r Range, c int, v float):
    rr := r.within(self.rows)
    for rr.start..rr.end |i|:
        self.d[i*self.cols + c] = v

var g Grid = {rows: 3, cols: 2, d: {0.0, 1.0, 2.0, 3.0, 4.0, 5.0}}
print(g[0..2, 1])   --> {1.0, 3.0}
print(g[1.., 0])    --> {2.0, 4.0}
g[.., 0] = -1.0
print(g[.., 0])     --> {-1.0, -1.0, -1.0}
```
Without a `Range` overload, `g[0..2, 1]` is the error 'An index must be `int`, found `Range`.' A decreasing range is not an index: 'A decreasing range cannot be an index.' A range index is not evaluated at compile time, so `const Z int = K[1..3, 1]` is a compile error.

In `g[f()..h(), 1] = v` and `+=`, the bounds are evaluated once, left to right with the other indexes. An assignment with a range alone (`t[1..] = v`) calls `@set_index` with a `Range` the same way, while reading `t[1..]` calls `@slice`.

### Special methods.

A function name that starts with `@` is a hook: a function that the compiler calls by name. A script can declare these hooks:

| Hook | Called for |
| -- | -- |
| [`@init`](#@init) | `T(...)` |
| [`@init_sequence`](#@init_sequence) | `T{a, b}` |
| [`@init_record`](#@init_record) | `T{k: v}` |
| `@deinit` | The value is [deinitialized](#deinitializers). |
| `@copy` | The value is copied. |
| `@clone` | `clone` |
| `@index`, `@set_index`, `@index_addr`, `@slice` | The index and slice [operators](#operator-methods). |
| `@get`, `@set` | Access to a field that is not declared. |
| `@send` | The value is sent to another thread. |

Any other `@` name is a compile error, so a misspelled hook is not declared as a plain method:
```cy
fn (&Foo) @dinit():    --> CompileError: Unknown hook `@dinit`. A function name can start with `@` only when it is a hook that the compiler calls, such as `@init` or `@deinit`.
    pass
```
The builtin modules also declare `@` functions that are part of the runtime (`@memcpy`, `@retain`, ...). They are not hooks, and a script cannot use them:
```cy
x := @bitCast(float, 1)    --> CompileError: `@bitCast` is internal to the builtin modules and cannot be used in a script.
```
The standard modules provide what a script needs from them under plain names, such as `c.memcpy`, `meta.consume` and `meta.enum_from_int`.

The `@get` method overrides field accesses for undeclared fields:
```cy
type Foo

fn (&Foo) @get(%name EvalStr) -> int:
    return name.len()

f := Foo{}
print(f.abc)
--> 3

print(f.hello)
--> 5
```

The `@set` method overrides field assignments for undeclared fields:
```cy
type Foo

fn (&Foo) @set(%name EvalStr, value int):
    print('setting %{name} %{value}')

f := Foo{}
f.abc = 123
--> setting abc 123
```
A `@set` that stores the value takes the receiver as `&&Foo`, since it changes the object:
```cy
type Bag:
    data Map[str, int]

fn (&&Bag) @set(%name EvalStr, value int):
    self.data[name] = value

fn (&Bag) @get(%name EvalStr) -> int:
    return self.data[name]

b := Bag{data: {}}
b.apples = 3
b.apples += 2
print(b.apples)
--> 5
```

## Tuples.
A tuple is declared with parentheses around its member fields:
```cy
type Vec2 struct(x float, y float)

-- Shorthand declaration.
type Vec(x float, y float)
```

If the fields share the same type, they can be declared in a field group:
```cy
type Vec3(x, y, z float)
```

Functions and methods can still be declared inside the type's namespace:
```cy
type Vec2(x float, y float)

fn (&Vec2) scale(s float):
    self.x *= s
    self.y *= s
```

Tuples can be initialized with member values in the order that the members were declared:
```cy
v := Vec2{3, 4}
```

The initializer literal can infer the target tuple type:
```cy
var v Vec2 = {3, 4}
```

Tuples can still be initialized with explicit field names:
```cy
v := Vec2{x: 3, y: 4}
```

### Newtypes.
A tuple with one field gives a value a type of its own. Other types with the same field type do not convert to it. The newtype costs nothing at runtime.

The field can be given by its type alone. Its name is then `0`, read as `x.0`, and the value prints like its literal:
```cy
type UserId(int)
type OrderId(int)

fn find(id UserId) -> str:
    return 'user %{id.0}'

u := UserId{42}
print(u)                 --> UserId{42}
print(find(u))           --> user 42
find(OrderId{42})        --> error: Expected argument `UserId`, found `OrderId`, ...
```
`int(u)`, `float(m)`, `str(n)` and the conversions of the other number types give back the field of a newtype that wraps that type. Converting a newtype of another type is a compile error: `float(u)` is 'Cannot convert `UserId` to `float`: the newtype wraps another type. Convert its field, `x.0`.' Only the unnamed field converts. The field of `type Secs(n float)` is read as `s.n`.

To let other modules make the value only through a function that checks it, declare the field private and give the type's module that function. Other modules cannot read `.0` or convert the value either, so the module gives a method for that:
```cy
-- ids.cy
type Email(-str)

fn Email::parse(s str) -> ?Email:
    if s.index('@') == none: return none
    return Email{s}

fn (&Email) text() -> str:
    return self.0
```
```cy
use ids './ids.cy'

e := ids.Email.parse('a@b.c').?
print(e.text())          --> a@b.c
ids.Email{'nope'}        --> error: Cannot access the private field `0` in `Email`. ...
```
A newtype compares with `==` and is a `Map` key by its field. `use` on the field (`type Title(use str)`) gives the newtype the methods of the wrapped type, see [type embedding](#type-embedding).

A newtype of a number type takes chosen operators of that type with `with Ops[...]`. Both operands and the result are of the newtype, except that a comparison gives a `bool`:
```cy
type Meters(float):
    with Ops[`+`, `-`, `<`]

a := Meters{1.5}
b := Meters{2}
print(a + b)             --> Meters{3.5}
print(-a)                --> Meters{-1.5}
print(a < b)             --> true
a * b                    --> error: Cannot find the symbol `*` for `Meters`.
a + 2                    --> error: Expected type `Meters`, found `int`.
```
`Ops` takes `+ - * / % ** && || ~ << >>` and `< <= > >=`. `-` also gives the unary `-a`, and the count of a shift (`<<`, `>>`) is of the field type. An operator left out stays an error, so a product of two lengths or a sum of two ids is not written by mistake.

The operators work like declared methods. A `<` listed in `Ops` sorts the newtype with `sort()` and finds it with `max()`. The operators also work through a borrow: `ra < rb` and `ra + b` for `ra &Meters`, and `m < b` in `for xs |&m|`.

`with Ops` is for a type with one field of a number type, named or not. For another field type, declare the operator as a [method](#operator-methods). These are compile errors:
- An operator that `Ops` does not take.
- An operator that the type also declares as a method.
- `==`, since a newtype compares already.

`Ops` is a name of core. A trait that the script declares as `Ops` is an ordinary trait.

`Ops` takes a list and no shorthand: `with Ops` alone is a compile error, and no operator comes with a newtype by default. The declaration names each operator that the newtype has, because the right set differs by the meaning of the value. Lengths add but do not multiply into a length, ids do not add at all, and a rank only orders. So list `>` too when the code writes `a > b`. `sort()`, `max()` and `min()` need only `<`.

An operator with another operand type, such as scaling a length by a number, is a method of the newtype:
```cy
type Meters(float):
    with Ops[`+`, `-`, `<`]

fn (Meters) `*`(k float) -> Meters:
    return Meters{self.0 * k}

print(Meters{1.5} * 2)   --> Meters{3.0}
```

What a newtype needs depends on its use:

| Use | Example | Declaration |
| --- | --- | --- |
| An id that keys a map and compares | `UserId`, `OrderId` | `type UserId(int)` |
| A value that a function has checked | `Email`, `Slug` | `type Email(-str)` with a `parse` function and a reader method in its module |
| A value that orders | `Rank`, `Version` | `type Rank(int)` with `with Ops[`<`]`, and `>` when written |
| A quantity with a unit | `Meters`, `Cents` | `type Meters(float)` with the operators that keep the unit, and methods for scaling |
| A text that takes the methods of `str` | `Title` | `type Title(use str)` |

At the edge of a program (input, JSON, a database), make the newtype from the plain value once, with `UserId{n}` or the checking function. Inside the program, pass the newtype. Read the plain value with `.0` or `int(u)` only where it leaves the program again.

## Type namespace.
Functions, constants, globals and type aliases can be declared within the type's namespace. Write the type, `::` and the name without spaces, `fn Node::@init()`. Spaces around `::` are allowed, and `cyber fmt` removes them. A type alias in the namespace can have type parameters (`type Node::Pair[K Any] = [2]K`, used as `Node.Pair[int]`). `Self` is an alias for the parent type:
```cy
type Node:
    value int
    next  ?^Node

fn Node::@init() -> Self:
    return Node{value: 123, next: none}

const Node::DefaultValue = 100

n := Node()
print(n.value)             --> 123
print(Node.DefaultValue)   --> 100
```

Besides `@init`, a function in the namespace that returns `Self` can make a value. Its name says how the value is made:
```cy
type Steps:
    comparisons int
    swaps       int

fn Steps::none() -> Steps:
    return {comparisons: 0, swaps: 0}

s := Steps.none()
```

## Type aliases.
A type alias refers to a different type. Once declared, the alias and the target type can be used interchangeably:
```cy
type Vec2:
    x float
    y float

type Pos2 = Vec2

pos := Pos2{x: 3, y: 4}
```

An alias cannot be part of its own target. `type L[K Any] = ?^L[K]` is 'The type alias is used before its target is known: ...'. So is a template alias whose target makes a type with a field that uses the alias (`next L[K]` in `type Node[K Any]:` for `type L[K Any] = ?^Node[K]`). Write the target type in the field, `next ?^Node[K]`.

## Enums.
An enum type is an exhaustive type where all possible values are defined by case members.
```cy
type Fruit enum:
    case apple
    case orange
    case banana
    case kiwi

fruit := Fruit.kiwi
print(fruit)       --> Fruit.kiwi
print(int(fruit))  --> 3
```

The memory representation of an enum defaults to `int`. Each case has an increasing value starting from 0.

Case names are unique in an enum. Declaring a second case with the same name is a compile error. The same holds for the cases of a choice and of a C union.

A dot literal can infer a target enum type:
```cy
fruit := Fruit.kiwi
fruit = .orange
print(fruit == Fruit.orange)   --> true
```

An optional target infers from its payload type, so a function that returns `?Fruit` can `return .orange`.

An enum takes methods like a struct. The receiver can be the value itself, and a `switch` expression gives one result for each case:
```cy
type Base enum:
    case bin
    case dec
    case hex

fn (Base) name() -> str:
    return switch self:
        case .bin => 'binary'
        case .dec => 'decimal'
        case .hex => 'hexadecimal'

print(Base.hex.name())   --> hexadecimal
```
To read a case from text, write a function that returns an option. A `case` takes several values:
```cy
fn parse_base(text str) -> ?Base:
    switch text.trim().lower():
        case 'bin', 'binary': return .bin
        case 'dec', 'decimal': return .dec
        case 'hex': return .hex
        else: return none

print(parse_base(' Binary ').?.name())   --> binary
print(parse_base('oct'))                 --> none
```
`E.cases()` returns every case in the order of declaration, as a vector `[N]E`. A loop over it goes through all of the cases, and a search in it reads a case from its name:
```cy
for Base.cases() |b|:
    print(b.name())
--> binary
--> decimal
--> hexadecimal

fn find_base(name str) -> ?Base:
    for Base.cases() |b|:
        if b.name() == name:
            return b
    return none
```
`E.from_name(text)` reads a case from its declared name, or gives `none`. A command or a tag in text then becomes an enum, and a `switch` on it must handle every case:
```cy
type Command enum:
    case list
    case quit

cmd := Command.from_name(words[0]) ?else:
    print('Commands: list, quit')
    return
switch cmd:
    case .list: show()
    case .quit: return
```
The name is compared as it is, so `Base.from_name('hex')` is `.hex` and `Base.from_name('HEX')` is `none`.

A case whose name is a keyword is declared in backticks. The backticks go with the name in a dot literal and after the type, but `from_name` takes the name without them:
```cy
type Action enum:
    case borrow
    case `return`

act := Action.from_name('return').?
switch act:
    case .borrow: lend()
    case .`return`: take_back()
```

An enum without payloads gives every value `e.name()`, the case as declared without the type. `Base.hex.name()` is `'hex'` when `Base` does not declare its own `name` as above. A `name` that the enum declares, of any signature, or a case named `name` hides the built-in method. The built-in method does not count for a trait that asks for `fn name() -> str`.

`str(e)` gives the same text as interpolation, so `Base.cases().join(', ')` is `Base.bin, Base.dec, Base.hex`.

An enum that declares its own `fn E::cases()` gets that one instead of the built-in function. The same goes for `fn E::from_name(...)`.

A list of some of the cases names the type on the first one only:
```cy
for {Base.bin, .hex} |b|:
    print(b.name())
```

### Enum `switch`.
`switch case` can match enum cases:
```cy
fn binary_search(arr []int, needle int, compare CompareFn) -> ?int:
    low := 0
    high := len
    while low < high:
        mid := low + (high - low) / 2
        switch compare(needle, mid):
            case .eq: return mid
            case .gt: low = mid + 1
            case .lt: high = mid
    return none
```

## Choices.
A choice type is an exhaustive type where only one defined case can be active. Each case member may contain a payload of an arbitrary type. An enum declaration becomes a choice declaration if one of the cases has a payload type specifier:
```cy
type Shape enum:
    case rectangle Rectangle
    case circle    Circle
    case triangle  Triangle
    case line      float
    case point 

type Circle(radius float)
type Rectangle(width, height float)
type Triangle(base, height float)
```

### Initialize choice.
A choice can be initialized with the case payload as an argument:
```cy
rect := Rectangle{width: 10, height: 20}
s := Shape.rectangle(rect)

-- Alternatively.
s = Shape.rectangle({width: 10, height: 20})

s = Shape.line(20)
```

A choice without a payload is initialized like an enum case:
```cy
s = Shape.point
```

When the type is known from the target, you can leave out the type name, both for a case with a payload and for one without. A `?Shape` target looks in `Shape`. An argument of an overloaded function tries the overloads whose parameter type has the case:
```cy
fn make(n int) -> ?Shape:
    if n == 0:
        return .point
    return .line(n)

shapes := []Shape{.line(20), .point}
```

### Choice `switch`.
`switch case` can match choice cases and capture the payload:
```cy
switch s:
    case .rectangle |r|:
        print('%{r.width} %{r.height}')
    case .circle |c|:
        print(c.radius)
    case .triangle |t|:
        print('%{t.base} %{t.height}')
    case .line |len|:
        print(len)
    case .point:
        print('a point')
    else:
        print('Unsupported.')
```

A `case` can name several cases of the choice. It captures their payload when they hold the same type, as Rust and Swift do. Without a capture, the payloads can differ:
```cy
type Token enum:
    case name   str
    case string str
    case int    int
    case float  float
    case end

fn show(t Token) -> str:
    return switch t:
        case .name, .string |s| => 'text ' + s
        case .int, .float => 'a number'
        case .end => 'the end'

print(show(.string('hi')))    --> text hi
print(show(.float(1.5)))      --> a number
```
`case .int, .float |n|` is a compile error: 'One capture takes payloads of one type: `.int` has `int` and `.float` has `float`. ...' A case without a body before `case .float |n|:` is the same error when its payload is of another type. In a `#switch`, the capture has the type of the case that matched.

Only a case of a choice has a payload to capture. A capture clause in a `switch` on another type is a compile error:
```cy
switch 1:
    case 1 |a|:
        pass
    else:
        pass
--> error: Only a case of a choice can capture a payload.
```

A method of a choice reads its payload with `switch self.*`:
```cy
type Approach enum:
    case value float
    case infinite int
    case undefined

fn (&Approach) number() -> ?float:
    switch self.*:
        case .value |v|: return v
        else: return none

print(Approach.value(2.5).number())     --> 2.5
print(Approach.undefined.number())      --> none
```
A `switch` expression also matches several values in one case, and a case can leave the function from a block:
```cy
fn sign(text str) -> ?float:
    s := switch text:
        case '', '+' => 1.0
        case '-' => -1.0
        else => float.parse(text) !else:
            return none
    return s
```

### Compare choices.
`==` compares the active cases first. Two values of the same case compare their payloads with `==`, and a case without a payload is equal to itself:
```cy
Shape.line(20) == Shape.line(20)   --> true
Shape.line(20) == Shape.line(30)   --> false
Shape.line(20) == Shape.point      --> false
Shape.point == Shape.point         --> true
```

A payload compares by the rules of its type, so a slice payload compares its elements (see [Comparison operators](#comparison-operators)). An optional choice can be compared with `none`.

### Unwrap choice.
A choice can be unwrapped with the `.!` operator. It returns the payload, or signals a thread panic if the expected case is not active:
```cy
s := Shape.line(20)
print(s.!line)     --> 20
```

## Traits.
A trait is a generic type that defines a common interface for implementing types:
```cy
type Shape trait:
    fn area() -> float
```

Types can be declared to implement a trait with the `with` keyword:
```cy
type Circle:
    with Shape
    radius float

fn (&Circle) area() -> float:
    return 3.14 * self.radius**2

type Rectangle:
    with Shape
    width  float
    height float

fn (&Rectangle) area() -> float:
    return self.width * self.height
```
An enum or a choice implements a trait the same way. The `with` lines come before the cases:
```cy
type Side enum:
    with Display
    case heads
    case tails

fn (&Side) text() -> str:
    return if (self.* == .heads) 'H' else 'T'

print([]Side{.heads, .tails}.join(' '))     --> H T
```
The `Tag` of a choice has the cases only, not the traits. An enum without payloads cannot implement `NoCopy`, since each use of a case copies it. For the same reason it cannot have a `@deinit` or a `@copy`: 'An enum without payloads cannot have a `@deinit`: its values are copied as bits and never destructed.' A `cunion` and an error set cannot have them either.

It is a compile error when a type is declared to implement a trait but does not satisfy the trait's interface. The implementing method must have the same number of parameters, the same parameter types and the same return type as the trait method. Implicit conversions such as `int` to `float` do not count, so `fn (&Circle) scale(k int)` does not implement `fn scale(k float)`.

A trait method without a body is a required method. A trait method with a body is a [default method](#default-methods).

> _Background._ A trait is nominal: a type implements it only when it says so with `with`. Go interfaces work the other way, where any type with the right methods fits. With the nominal rule, a method that happens to have the name of a trait method never changes what a type does, for example how it prints.

### Receivers of trait methods.
A trait method is declared without a receiver. It is called through a shared view of the value (`^Dyn[Shape]`, `&Dyn[Shape]`, `self` of a default method), and other borrows of the value can be in use at that time. So the method that implements it takes a shared borrow `&T`.

A method with an exclusive receiver `&&T` does not implement a trait method:
```cy
type Grow trait:
    fn push(x int)

type Box:
    with Grow
    --> CompileError: `Box` does not implement `fn push(Grow, int) -> void` from `Grow`. The method `push` takes an exclusive borrow `&&Box`, but a trait method takes a shared borrow `&Box`. Keep what `push` changes behind a reference `^T`, or call `push` on `Box` without the trait.
    xs []int

fn (&&Box) push(x int):
    self.xs += x
```

There are two ways out. You can call the `&&T` method on the type itself and keep it out of the trait. Or you can keep the value that the method changes behind a reference. The exclusive borrow rule does not hold behind a `^T`, so the method can take `&T`:
```cy
type Items:
    xs []int

type Box:
    with Grow
    items ^Items

fn (&Box) push(x int):
    self.items.xs += x

var g ^Dyn[Grow] = ^Box{items: ^Items{xs: {}}}
g.push(1)
```
The compiler does not check a borrow that points into a value behind a `^T`. Do not keep such a borrow over a call that can resize the value.

When a type has both a `&T` and a `&&T` method with the signature of the trait method, the `&T` method implements the trait.

A method that takes the receiver by value, as `^T` or as `sink T` implements the trait for a template constraint (`fn size_of[T Sized](x T)`). However, the type cannot be used as a `Dyn` value: '`Unit` cannot be used as `Dyn[Sized]`. The method `size` takes the receiver as `Unit`, but a call through `Dyn` passes a shared borrow `&Unit`. Declare the method as `fn (&Unit) size(...)`.' For the same reason, such a type cannot take over a default method of the trait. It has to declare that method itself.

### Dynamic dispatch.
A trait is a generic type, so it needs to be wrapped in a `Dyn` container to become a dynamic dispatch value. Implementing types become assignable to a `Dyn` reference type:
```cy
var s ^Dyn[Shape] = ^Circle{radius: 2}
print(s.area())       --> 12.56

s = ^Rectangle{width: 4, height: 5}
print(s.area())       --> 20.0
```

An optional `?^Dyn[Shape]` takes an implementing reference too, so a parser returns `^Circle{...}` or `none`. `== none` reads the tag of the option, so it works even though `^Dyn[Shape]` has no `==` of its own:
```cy
fn parse(text str) -> ?^Dyn[Shape]:
    r := float.parse(text) !else return none
    return ^Circle{radius: r}

print(parse('x') == none)       --> true
print(parse('1').?.area())      --> 3.14
```

Shapes of different types go in one list as `[]^Dyn[Shape]`. A call on an element, including in a key function, reaches the method of its own type:
```cy
shapes := []^Dyn[Shape]{^Circle{radius: 1}, ^Rectangle{width: 4, height: 5}}
shapes.sort_by_key(|s| s.area())
for shapes |s|:
    print(s.area())
```

### Default methods.
A trait method with a body is a default method. An implementing type that does not declare the method gets it:
```cy
type Shape trait:
    fn area() -> float
    fn name() -> str

    fn describe() -> str:
        return '%{self.name()} with area %{self.area()}'

type Circle:
    with Shape
    radius float

fn (&Circle) area() -> float:
    return 3.14 * self.radius**2

fn (&Circle) name() -> str:
    return 'circle'

c := Circle{radius: 2}
print(c.describe())       --> circle with area 12.56

var s ^Dyn[Shape] = ^Circle{radius: 1}
print(s.describe())       --> circle with area 3.14
```
The default method can be called on the implementing type and through a `Dyn` value. A default method with a `scope`
result (`fn via() -> scope &It: return self.fst()`) borrows from the receiver: `v := b.via()` marks what `b` lends, like
`b.fst()`, and its `return` must point to what `self` borrows. With another `scope` parameter (`fn via(scope o &It) ->
scope &It`), the `return` must point to what that parameter borrows, so `return self.fst()` is the error 'The returned
borrow must point to what the `scope` parameter `o` borrows.'.

A type overrides a default method when it declares a method with the same name and the same signature:
```cy
type Square:
    with Shape
    width float

fn (&Square) area() -> float:
    return self.width * self.width

fn (&Square) name() -> str:
    return 'square'

fn (&Square) describe() -> str:
    return 'a square of %{self.width}'

print(Square{width: 2}.describe())       --> a square of 2.0
```
A method of the type can have the same name as a default method. Its parameter types decide what happens:
- With the same parameter types, it takes the place of the default method. If its return type is not the one from the trait, the type does not implement the trait: '`Square` does not implement `fn describe(Shape) -> str` from `Shape`.'
- With other parameter types, it is another overload, and the type still gets the default method.

A trait can have overloads too, with a default for some or for all of them. A default method can call another overload on `self`.

A field, or a function without a receiver, keeps out the default methods that have the same name.

Inside a default method, `self` is the receiver seen through the trait. Its type is the shared borrow `&Dyn[Shape]`. It can call the other methods of the trait, required or default, and it can be passed to a function that takes a `&Dyn[Shape]`. A call on `self` is a dynamic dispatch, so it reaches the method of the implementing type, including an override of another default method.

`self` knows nothing else about the implementing type. A field access is a compile error:
```cy
type Shape trait:
    fn describe() -> str:
        return 'radius %{self.radius}'
        --> CompileError: Field `radius` does not exist in `&Dyn[Shape]`. A default method of a trait cannot access the fields of the implementing type, only the methods of the trait.
```
To use a value of the type, declare a required method that returns it and call that method.

The other rules:
- A trait method is declared without a receiver, and a default method always takes the receiver as a shared borrow. There is no default method with an exclusive receiver `&&T`, and a `&&T` method does not implement a trait method. See [Receivers of trait methods](#receivers-of-trait-methods).
- A default method of a generic trait can use the template parameters of the trait. A template type gets default methods like any other type.
- The body is compiled for each type that gets the default method. A default method that every implementing type overrides is not checked.
- When two traits of a type have a default method with the same name and the same parameter types, the type must declare the method itself. Otherwise the error is '`Both` gets the default method `side` from both `Left` and `Right`. Declare `side` for `Both` to say what it does.' The declared method implements both traits when its signature matches both.
- A default method of one trait does not implement a required method of another trait: '`Both` has the method `side` only as a default method of `Left`. Declare `side` for `Both` to implement `Right`.'
- A default method cannot be a generator ('A default method of a trait cannot be a generator.') and cannot have a template parameter ('A default method of a trait cannot have a template parameter.').

## Type evaluation.
A `type X const:` declaration runs its body at compile time and names the type that the body returns. It picks one of several types from a compile-time value, such as the system that compiles the program:
```cy
use meta

type UnixPath:
    text str

type WinPath:
    text str

fn UnixPath::sep() -> str:
    return '/'

fn WinPath::sep() -> str:
    return '\\'

fn (&UnixPath) join(name str) -> UnixPath:
    return {text: self.text + UnixPath.sep() + name}

fn (&WinPath) join(name str) -> WinPath:
    return {text: self.text + WinPath.sep() + name}

type Path const:
    if meta.system() == .windows:
        return WinPath
    return UnixPath

p := Path{text: 'home'}.join('notes.txt')
print(p.text)              --> home/notes.txt (on macOS and Linux)
const Sep = Path.sep()     -- A constant: `Path` is known at compile time.
print(type.name(Path))     --> UnixPath
```
Code that uses `Path` is written once for both systems. The name stands for the returned type like a [type alias](#type-aliases). A value, an initializer (`Path{...}`, `Path(...)`), a member (`Path.sep()`), a method (`p.join(...)`) and `meta.has_decl(Path, 'sep')` are those of `UnixPath`, at runtime and in a compile-time evaluation.

A method cannot be declared with the name of a `const` type that returns an existing type. `fn (&Path) is_abs()` would be a method of `UnixPath` on one system and of `WinPath` on the other, so the program would compile on one system and fail on the other. It is the compile error '`is_abs` cannot be declared for `Path`: the `const` body returns the existing type `UnixPath`. Declare it for `UnixPath`.' Declare the method for each type instead.

A type that the body creates takes methods, see [Inline type creation](#inline-type-creation).

## Type templates.
Type declarations can include template parameters. Unlike function parameters, template parameters accept types by default, not values of types. A **generic** type specifier constrains the type that is provided. The `Any` generic type allows any type:
```cy
type MyContainer[T Any]:
    id    int
    value T

fn (&MyContainer[]) get() -> T:
    return self.value
```

Expanding the type template generates a variant of the type:
```cy
a := MyContainer[str]{id: 123, value: 'abc'}
print(a.get())     --> abc
```
Expanding the template with the same parameters returns the same generated type. The generated type is always memoized from the input parameters.

`T(0)` and `T(1)` make the numbers of the parameter type. A template can then compute over `int`, `float` and a number type of your own that has `@init(n int)` and the operators. `examples/matrix.cy` solves a linear system the same way in `float` and in exact fractions:
```cy
type Matrix[T Any]:
    rows int
    cols int
    data []T

fn Matrix[]::zero(rows int, cols int) -> Self:
    return {rows: rows, cols: cols, data: []T(rows * cols, T(0))}

fn (&Matrix[]) @index(r int, c int) -> T:
    return self.data[r * self.cols + c]

fn (&&Matrix[]) @set_index(r int, c int, v T):
    self.data[r * self.cols + c] = v

fn (&Matrix[]) trace() -> T:
    sum := T(0)
    for 0..self.rows |i|:
        sum += self[i, i]
    return sum
```

### `const` template parameter.
Template parameters can accept const values other than types with the `const` modifier:
```cy
type MyArray[T Any, const N int]
```
A `const` parameter can be an integer (`int`, `byte`, `i32`, ...), a `bool`, an enum, an `EvalStr`, or a function symbol (`fnsym`). Any other parameter type is a compile error. The value is a compile-time constant inside the template body, so it can drive `#if` and be expanded to a runtime value:
```cy
type Lvl enum:
    case low
    case high

type Tag[const S EvalStr, const L Lvl]:
    v int

fn (&Tag[]) name() -> str:
    #if L == .high:
        return S + '!'
    #else:
        return S

t := Tag['warn', .high]{v: 1}
print(t.name())               --> warn!
print(type.name(Tag['warn', .high]))   --> Tag['warn', Lvl.high]
```
Instances are memoized by value: `Tag['a', .low]` and `Tag['a', .low]` are the same type, while `Tag['a', .low]` and `Tag['b', .low]` are different types.

An enum parameter can keep a state in the type. A function that takes only one state then checks the order of the steps before the program runs:
```cy
type DoorState enum:
    case closed
    case open

type Door[const S DoorState]:
    name str

fn open(d Door[.closed]) -> Door[.open]:
    return {name: d.name}

fn close(d Door[.open]) -> Door[.closed]:
    return {name: d.name}

d := close(open(Door[.closed]{name: 'front'}))
print(type.name(type.of(d)))    --> Door[DoorState.closed]
```
Opening a door twice is a compile error:
```cy
open(open(d))
--> error: Expected argument `Door[DoorState.closed]`, found `Door[DoorState.open]`, when calling `fn open(Door[DoorState.closed]) -> Door[DoorState.open]`.
```

### Template specialization.
Wrap a [type evaluation](#type-evaluation) as a type template to specialize the template from its template parameters:
```cy
type MyContainer[T Any] const:
    if T == int:
        return IntContainer
    else:
        return GenericContainer[T]

a := MyContainer[int]{1, 2, 3}
```

A `const` parameter can pick the type, so an enum can name type constructors where the language has no higher-kinded types. A function template that takes the same parameter picks its code with `#if`, and a function written over it works for each constructor:
```cy
type Kind enum:
    case option
    case list

type App[const K Kind, T Any] const:
    #if K == .option:
        return ?T
    #else:
        return []T

fn pure[const K Kind, T Any](x T) -> App[K, T]:
    #if K == .list:
        return {x}
    #else:
        return x

print(type.name(App[.list, int]))    --> []int
print(pure[.option, int](3))         --> 3
print(pure[.list, int](3))           --> {3}
```
`examples/monads.cy` writes `sequence` once for options, lists and results this way. The set of constructors is closed: a new one is a new case of the enum and a new branch in each function.

# Control flow.
<table><tr>
<td valign="top">

* [Branching.](#branching)
  * [`if` statement.](#if-statement)
  * [`if` expression.](#if-expression)
  * [`and` expression.](#and-expression)
  * [`or` expression.](#or-expression)
* [Iterations.](#iterations)
  * [Infinite `while`.](#infinite-while)
  * [Conditional `while`.](#conditional-while)
  * [`for` range.](#for-range)
  * [`for` each.](#for-each)
  * [`break` statement.](#break-statement)
  * [`continue` statement.](#continue-statement)
</td><td valign="top">

* [`switch` matching.](#switch-matching)
  * [`case` range.](#case-range)
  * [`case` fallthrough.](#case-fallthrough)
  * [`switch` expression.](#switch-expression)
* [`begin` block.](#begin-block)
* [Error branching.](#error-branching)
</td>
</tr></table>

[^top](#table-of-contents)

## Branching.

### `if` statement.
The `if` and `else` statements branch execution depending on conditions. The `else` clause can contain a condition that is only evaluated if the previous if/else conditional evaluated to `false`:
```cy
a := 10
if a == 10:
    print('a is 10')
else a == 20:
    print('a is 20')
else:
    print('neither 10 nor 20')
```
An `else` with a condition is written `else cond:`. `else if cond:` and `elif cond:` are compile errors that say so.

### `if` expression.
An `if` expression evaluates to a value depending on the condition.
Unlike the `if` statement, the `if` expression cannot contain `else` conditions:
```cy
x := 123
b := if (x > 100) 1 else 0
```
It fits where a statement does not, such as inside a string template:
```cy
n := 3
print('%{n} %{if (n == 1) 'coin' else 'coins'}')   --> 3 coins

fn count(n int, word str) -> str:
    return if (n == 1) '1 %{word}' else '%{n} %{word}s'
```
An `else none` makes the result an option, even without a target type. For example, the lambda `|s| if (s.len() > 3) s else none` returns a `?str`.

A branch that does not return, such as `panic(...)` or `os.exit(1)`, gives no type. The result has the type of the other branch:
```cy
port := if (args.len() < 2) panic('no port') else int.parse(args[1])!
```
A `switch` expression does the same: `case 0 => panic('zero')` takes the type of the cases that give a value.

An expression of type `never` has no value, so it cannot be an operand (`1 + panic('x')`) or be converted (`int(panic('x'))`). It can only be the right side of a comparison of simple values (`1 < panic('x')`), or the right side of `and`, `or` or `?else`.

`?else` binds tighter than the `else` of an `if` expression, so it goes with one branch. To use it for the whole `if`, put the `if` in parentheses:
```cy
n := (if (args.len() > 0) parse_n(args[0]) else ask()) ?else os.exit(1)
k := if (args.len() == 1) parse_n(args[0]) ?else os.exit(1) else 10
```

### `and` expression.
`and` evaluates to `true` if both operands are `true`. Otherwise, it evaluates to `false`. If the left operand is `false`, the evaluation of the right operand is skipped:
```cy
true and true    --> true
true and false   --> false
false and true   --> false
false and false  --> false

a := 10
if a > 5 and a < 15:
    print('a is between 5 and 15')
```

Because the right side is skipped, a loop that checks every input and remembers a failure puts the check first. `all_ok and check(t)` would stop checking after the first failure:
```cy
all_ok := true
for args |t|:
    all_ok = check(t) and all_ok
if !all_ok:
    os.exit(1)
```

### `or` expression.
`or` evaluates to `true` if at least one of the operands is `true`. Otherwise, it evaluates to `false`. If the left operand is `true`, the evaluation of the right operand is skipped:
```cy
true or true     --> true
true or false    --> true
false or true    --> true
false or false   --> false

a := 10
if a == 20 or a == 10: 
    print('a is 10 or 20')
```

## Iterations.

### Infinite `while`.
The `while` keyword starts an infinite loop that continues to run the code in the block until a `break` or `return` is reached:
```cy
count := 0
while:
    if count > 100:
        break
    count += 1
```

### Conditional `while`.
When the `while` clause contains a condition, the loop continues to run until the condition is evaluated to `false`:
```cy
running := true
count := 0
while running:
    if count > 100:
        running = false
    count += 1
```

### `for` range.
A `for` loop can iterate over a range from a start `int` (inclusive) to a target `int` (exclusive):
```cy
for 0..4:
    performAction() 
```

The loop's counter variable can be captured:
```cy
for 0..100 |i|:
    print(i)   --> 0, 1, 2, ... , 99
```

When `..=` is used, the target `int` is inclusive:
```cy
for 0..=100 |i|:
    print(i)   --> 0, 1, 2, ... , 100
```

To decrement the counter instead, use either `..>` or `..>=`:
```cy
for 100..>=0 |i|:
    print(i)   --> 100, 99, 98, ... , 0
```

`step_by(k)` on a range in parentheses moves the counter `k` at a time. It takes each of the forms above. The range
gives the direction, so `k` is 1 or more:
```cy
for (0..10).step_by(3) |i|:
    print(i)   --> 0, 3, 6, 9

for (10..>0).step_by(3) |i|:
    print(i)   --> 10, 7, 4, 1
```
A constant step below 1 is the compile error 'Expected a step of 1 or more, found 0.' A variable step below 1 panics with
the same message when the loop starts. The counter never passes the end, so `(0..=int.max).step_by(2)` stops at
`int.max - 1` without an overflow.

The parentheses are needed. `for 0..n.step_by(2)` would call `step_by` on `n`, and is a parse error that says so.

A `Range` value has the same `step_by` (`r := 0..10`, `for r.step_by(4) |i|:`), which returns a `RangeStep` iterator.
`#for` takes `step_by` too.

### `for` each.
The `for` clause can iterate over a value whose type has two methods. `iterator()` returns a cursor, where the loop starts. `next(cursor)` returns the next value and moves the cursor, or returns `none` at the end.

A `Slice` or a `Map` has an `int` cursor, the index of the next element, and `next` takes it as `&int`. Only the loop sees the cursor, so `next` can take it as `&&S` and replace a managed value in it. A linked list moves a node reference along:
```cy
type Node:
    value int
    next  ?^Node

type List:
    head ?^Node

fn (&List) iterator() -> ?^Node:
    return self.head

fn (&List) next(cur &&?^Node) -> ?int:
    n := cur.* ?else return none
    cur.* = n.next
    return n.value

for list |v|:
    print(v)
```

A `Slice` can be iterated. The element value returned from an iterator's `next()` can be captured in the `|_|` clause:
```cy
arr := {1, 2, 3, 4, 5}

for arr |n|:
    print(n)
```
The values come first and the name goes in `|_|`. `for n |{1, 2}|:` is a parse error that says so.

Iterating a `Map` yields `MapEntry` values:
```cy
map := Map[str, int]{a: 123, b: 234}

for map |entry|:
    print(entry.key)
    print(entry.value)
```

A counting index can be captured before the **each** variable. The count starts at 0 for the first value:
```cy
arr := {1, 2, 3, 4, 5}
for arr |i, val|:
    print('index %{i}, value %{val}')
```

The each variable receives a copy of the element. To iterate by borrow instead, write `&` before the name. The variable is then a borrow (`&T`) of the element, and nothing is copied:
```cy
arr := Array[str]{'a', 'bc'}
for arr |&val|:
    print(val.len())

for arr |i, &val|:
    print('index %{i}, length %{val.len()}')
```
Iteration by borrow is required when the element type cannot be copied. `Array` and `Slice` support it. A type supports it by declaring `next_borrow(idx &int) -> scope ?&T` next to `next`. The iterable is borrowed during the loop, so it cannot be modified in the loop body.

`&&` before the name borrows each element exclusively (`&&T`), so the body changes the elements in place:
```cy
type Dir:
    path str
    bytes int

dirs := []Dir{{path: '/data/a', bytes: 10}, {path: '/data/b', bytes: 20}}
for dirs |&&d|:
    d.path = d.path[6..]    -- 'a', 'b'
    d.bytes *= 2

for nums |i, &&n|:
    n.* += i                -- An element that is no struct is written through `.*`.
```
`for xs |&&x|:` is `for 0..xs.len() |i|:` with `x := &&xs[i]` at the start of the body. The element stays borrowed to the end of the body.

This form does not take every iterable:
* `xs` must be a variable (such as a `&&[]T` parameter) or a field path of one (`for self.items |&&x|:`). Another iterable is the parse error '`|&&x|` changes the elements of a variable or of a field (`for xs |&&x|:`, `for self.items |&&x|:`). Keep the list in a variable first.'
* `xs` must be a list (`[]T`, `Array[T]`), a vector or a span. A map or an iterator is the compile error '`|&&x|` changes the elements of a list or a vector in place, but `Map[str, int]` is neither. Iterate it with `|x|` or `|&x|`.'
* `xs` cannot be a list that a global holds, because a call in the body could move its elements. Change such a list by index instead (`for 0..G.len() |i|: G[i].n = 1`).

The body cannot change, read or loop over the list itself while an element is borrowed. The errors are 'This needs exclusive access to `xs`, but another borrow of it is alive.' and 'Cannot borrow `xs` while an exclusive borrow of it is alive.' So `|&&|` loops nest over different lists, not over a list of lists.

Like a hand-written borrow, the loop cannot be nested with an exclusive borrow of another field of the same receiver. The outer loop then copies (`for self.sizes |s|:`) or uses an index.

You cannot assign to a field of the copied each variable of a list or a vector. The copy would change and the element would not. `for dirs |d|: d.path = 'x'` (or `d.n += 1`) is the compile error '`d` is a copy of the element, so this changes only the copy. Write `|&&d|` to change the elements in place, or assign the copy to a new variable.' An element of a vector field is a field too (`d.v[0] = 1`).

These are allowed:
* Assigning the whole variable (`d = Dir{...}`). Its fields can change after that.
* Changing a copy in a new variable (`e := d`, then `e.path = 'x'`).
* Writing through a reference in the element (`d.p.n = 1` with `p ^Node`) or to an element of a list field (`d.items[0] = 1`). Both share their memory with the element.

A method that changes its receiver (`d.grow()` of `&&self`) and an explicit borrow (`p := &&d`) are not checked.

An iterator can fail. When `next` returns `!?T`, an error ends the loop and runs the `else` block after the body. The optional `|err|` capture of the block holds the error. The block is required, because the error is handled where the loop is written. An iterator that ends without an error skips the block:
```cy
p := os.cmd({'tail', '-n', '20', 'app.log'}).start()!
for p.lines() |line|:
    print(line)
else |err|:
    print('stopped: %{err}')
```
The `else` block may reach its end, `break`, or `return`. These are compile errors:
* Leaving out the `else` block of a loop whose iterator can fail. The error names the type of `next`.
* An `else` block after a loop whose `next` returns `?T`.
* `continue` in the `else` block. The iterator failed and is not asked again.

A borrow of an iterable is iterated like the iterable. In this example, `for a.* |x|:` would be the same loop:
```cy
fn total(a &[]int) -> int:
    s := 0
    for a |x|:
        s += x
    return s

b := {1, 2, 3}
print(total(&b))    --> 6
```

### `break` statement.
The `break` statement exits the current parent loop prematurely:
```cy
for 0..10 |i|:
    if i == 4:
        break
    print(i)
```

### `continue` statement.
The `continue` statement skips the rest of the current loop iteration and resumes execution on the next iteration:
```cy
for 0..10 |i|:
    if i == 4:
        -- Skips printing `4`.
        continue
    print(i)
```

## `switch` matching.
The `switch` statement matches on a control expression and branches to the case with a matching condition. Multiple cases can be grouped together with a comma separator:
```cy
val := 1000
switch val:
    case 100:
        print('val is 100')
    case 200, 300:
        print('combined case')
    else:
        print('val is %{val}')
```
An `else` case is the fallback. It is branched to when no other case matches.

A switch statement requires an `else` case unless the type is [`exhaustive`](#enum-switch): an enum, a choice or an [error set](#error-set-type). A `switch` on one of those that misses cases and has no `else` is a compile error that lists them: 'The `switch` on `Fruit` does not handle `.kiwi` and `.pear`. Add a `case` for each, or an `else`.' For the missing cases, `cyber-lsp` offers a quick fix. It adds a `case` for each after the last case, with a body that panics with 'TODO'.

### `case` range.
Case ranges can be declared for integer types. Unlike other range clauses, a case range's last value is inclusive:
```cy
val := 50 
switch val:
    case 0..100:
        print('at or between 0 and 100')
    case 'a'..'z', 'A'..'Z', '0'..'9', '_':
        print('an identifier character')
    else:
        print('val is %{val}')
```
A range can start below zero (`case -5..5`). Both ends must be values of the switched type: `case 6..1000` on an `i8` is the compile error 'The range end `1000` does not fit `i8`.' An `r8` takes `0..255`, and an `r64` is compared without a sign (`case 0x8000_0000_0000_0000..0xffff_ffff_ffff_ffff`).

### `case` fallthrough.
When a case is declared without a body, it falls through to the next case:
```cy
val := 1000
switch val:
    case 100
    case 200
    case 1000:
        print('handle case')
    else:
        print('val is %{val}')
```

A case without a body needs a `case` after it. As the last case, or before `else`, it is the compile error 'A `case` without a body falls through to the next one, but no `case` follows it.' Fold it into the case that it means, or drop it.

### `switch` expression.
The result of a `switch` statement can be assigned to a variable. Each case gives a value, or leaves the statement:
```cy
shu := switch pepper:
    case 'bell'     => 0
    case 'anaheim'  => 500
    case 'jalapeño' => 2000
    case 'serrano'  => 10000
    else => -1
```

A case can leave instead of giving a value. It is then `=> continue`, `=> break` or `=> return x`, or a block that ends in one of them or in a call that does not return (`panic`, `os.exit`). A jump can also be inside the value, as `?else continue`. In this loop, a line of input that does not fit is skipped where it is sorted out:
```cy
for lines |line|:
    f := line.split('|')
    last := switch f[2]:
        case 'ipv4' => first.add(size - 1) ?else continue
        case 'ipv6' => (first.prefix(size) !else continue).last()
        else => continue
    ranges += Range{first: first, last: last}
```
A block case of a `switch` expression that reaches its end is the compile error 'A case of a `switch` expression gives a value, `case {cond} => {expr}`, or leaves with `return`, `break`, `continue` or a call that does not return, such as `panic`.'

A `switch` expression in which every case leaves is the compile error 'A `switch` expression needs a case that gives a value, `case {cond} => {expr}`.'

## `begin` block.
A `begin` block executes its body statements within a new scope:
```cy
a := 123

begin:
    a := 234
    print(a)
    --> 234    

print(a)
--> 123
```

## Error branching.
See [Error handling](#error-handling).

# Functions.

<table><tr>
<td valign="top">

* [Function declaration.](#function-declaration)
  * [Function overloading.](#function-overloading)
  * [Parameter groups.](#parameter-groups)
  * [Named parameters.](#named-parameters)
* [Function values.](#function-values)
  * [Lambdas.](#lambdas)
  * [Inferred lambdas.](#inferred-lambdas)
  * [Closures.](#closures)
  * [Function pointer types.](#function-pointer-types)
  * [Function union types.](#function-union-types)
</td><td valign="top">

* [Function calls.](#function-calls)
* [Function templates.](#function-templates)
  * [Generic functions.](#generic-functions)
  * [Infer parameter.](#infer-parameter)
</td>
</tr></table>

[^top](#table-of-contents)

## Function declaration.
Functions must be declared with a name:
```cy
use math

fn dist(x0, y0, x1, y1 float) -> float:
    dx := x0 - x1
    dy := y0 - y1
    return math.sqrt(dx**2 + dy**2)
```

A function cannot reference local variables outside of it unless it is a [lambda](#lambdas):
```cy
a := 1

fn foo():
    print(a)    --> error: Undeclared variable `a`.
```

A `return` without a value returns from a function that returns `void` (or has no return type) or `!void`. For `!void`, it is the success. In a [generator](#generators), it ends the generator.

In a function, method or lambda with any other return type, it is a compile error: 'Expected a return value of type `int`. A `return` without a value is for a function that returns `void` or `!void`.' It does not return `none` from a function that returns `?T`. Write `return none` there.
```cy
fn log(x int):
    if x < 0:
        return          -- OK
    print(x)

fn half(x int) -> int:
    if x == 0:
        return          --> CompileError: Expected a return value of type `int`.
    return x / 2
```

Functions can only return one value. To return several, declare a [tuple](#tuples) type and return that:
```cy
type Pair(a int, b int)

fn f() -> Pair:
    return {1, 2}

p := f()
print(p.a + p.b)    --> 3
```
A return type that lists several types, `-> (int, int)`, and `return 1, 2` are parse errors that say so.

A function can be named like a builtin type, as `random.int` and `random.float` are. In the module that declares it, a type position still names the builtin type, and a call calls the function:
```cy
fn float() -> float:      -- returns the builtin `float`
    return 1.5

fn half(a ^float) -> !float:  -- `^float` and `!float` also name the builtin `float`
    return a.* / 2

xs := [2]float{float(), 2.0}
```
A function is not a type. Any other function name in a type position is a compile error: `fn foo() -> foo` and `fn g(x foo)` report 'Expected a type, but `foo` is a `func`.'

To take a function as a template argument, name its signature with `fnsym`: `type Fn1 = fnsym(int) -> int`, then `type W[const F Fn1]`.

### Passing arguments.
A `str`, a `^T`, a function value, and a struct, an option or a choice made of them are lent to the function. The caller keeps the value and releases it after the call, so a call that only reads the parameter copies nothing:
```cy
fn count(s str) -> int:
    return s.len()

name := read_name()
print(count(name))      -- `name` is not copied.
```
The function copies the parameter where it keeps it: a field of a returned value, an element of a list, a closure that captures it. A function that replaces the parameter or a member of it (`s = s.trim()`, `&&s`, `r.name = n`, `move r.name`, a method with a `&&Self` receiver such as `r.bump()`) gets its own copy when it starts. A move of the whole parameter (`move s`) moves a copy made there. Either way the caller's value does not change. A `generator fn` also copies such parameters, because it runs after the call returns.

A struct is lent when every member that owns memory is a `str`, a `^T`, a function value or such a struct, and neither it nor a member has a `@copy` or a `@deinit` of the program. Copying it or releasing it then runs no code of the program, so who does it is not seen:
```cy
type Record:
    name  str
    score int

fn better(a Record, b Record) -> bool:
    return a.score > b.score

a, b := records[0], records[1]
print(better(a, b))     -- `a` and `b` are not copied.
```
An option is lent when its payload is lent (`?str`, `?Record`, `?^Node`). A choice is lent the same way as a struct: every payload that owns memory is lent, and no payload runs a `@copy` or a `@deinit` of the program. Writing a payload or a member of one (`t = .word(s)`, `t.!pair.a = s`, `o?.bump()`, a `&&Self` method of the choice) makes the function copy the parameter when it starts, as for a struct.

A value read through a raw pointer (`buf[i]` of a `Ptr[T]`) is lent as it is: the program keeps the memory alive while the function runs, as for any other use of the pointer.

Since the argument is the caller's value, a call cannot also borrow that value exclusively: `x.absorb(x)` with `fn (&&Rec) absorb(o Rec)` is the error 'Cannot pass an exclusive borrow of `x` together with another argument that borrows `x`.' Pass a copy instead (`y := x`, then `x.absorb(y)`).

Other values that own memory, such as a list, an option of a list, or a struct with a list field or a `@copy`, are copied into the function, which owns its copy. A `NoCopy` value (a map, an `Array`, a struct with a `@deinit` and no `@copy`) read from a local is moved into it. A [`sink` parameter](#sink-parameter) also owns its argument: an argument read from a local is moved into it.

### Function overloading.
Functions can be overloaded by their type signature:
```cy
fn foo() -> int:
    return 2 + 2

fn foo(n int) -> int:
    return 10 + n

fn foo(n, m int) -> int:
    return n * m

print(foo())         --> 4
print(foo(2))        --> 12
print(foo(20, 5))    --> 100
```
A call picks the overload whose parameter types match the arguments without implicit conversions, regardless of declaration order. If no overload matches exactly, the call uses the first declared overload that accepts the arguments with implicit conversions (such as `int` to `float`). A negated value matches like the value itself: `-x` of an `int` `x` matches `int` first.

An integer literal, or an expression of integer literals such as `7 / 2`, matches `int` parameters first. For example, `float(7 / 2)` is `3.0`, since `float` has an overload for `int`. Here `show` picks by the type of the argument, not by the declaration order:
```cy
fn show(x float) -> str:
    return 'float'
fn show(n int) -> str:
    return 'int'

n := 3
print(show(n))       --> int
print(show(2.5))     --> float
print(show(4))       --> int
```
An overloaded name used as a value needs a function type to pick one overload. This is the declared type of a variable, a parameter, a field or a return. It can be `fn(...)`, `Func[...]`, `&OpaqueFunc[...]` or an option of one. The overload whose signature fits the type is used. Without such a type, or when not exactly one overload fits, it is a compile error:
```cy
fn twice(n int) -> int:
    return n * 2
fn twice(s str) -> str:
    return s + s

var f fn(int) -> int = twice
print(f(4))          --> 8
```
`g := twice` reports '`twice` names 2 overloaded functions, so it cannot be used as a value without a function type. ...'.

An `fnsym` template argument picks the same way: with `type W[const F fnsym(int) -> int]`, `W[twice]` takes `fn twice(n int) -> int`.

A parameter type of a function type can be `sink`: `fn(sink str) -> int` is the type of `fn eats(sink s str) -> int`. The function owns the argument, while a `fn(str) -> int` borrows it, so the two types are different. Passing `eat` with a `str` parameter to `fn(sink str) -> int` reports 'Expected argument `fn(sink str) -> int`, found `fn(str) -> int`, ...'. A lambda with a `sink` parameter has the same type as such a function: `fn(sink s str) => s.len()` is a `fn(sink str) -> int`, and a local passed to it moves in. An [inferred lambda](#inferred-lambdas) (`|s| s.len()`) takes `sink` from the target type.

A function name is already a value, so pass the name itself to a function type parameter. Borrowing it is a compile error. `&twice` reports 'Cannot borrow the function `twice`. A function is already a value: `f := twice`.', and `&&twice` reports 'Cannot exclusively borrow the function `twice`. ...'.

Some arguments take their type from the parameter. Such an argument does not match an overload when it cannot be made for the parameter, and the call goes on to the next overload:
* `none` for a parameter that is not a `?T`.
* An enum literal like `.red` for a type without that member.
* An initializer literal like `{1, 2}` for `int`.
* An [inferred lambda](#inferred-lambdas) for a parameter that is not a function type or that has another number of parameters.
* An argument that cannot be evaluated at compile time, like a local, a lambda or an initializer `{x: 1}`, for a compile-time parameter (`fn g(%T type, x T)`, `fn n(%N int)`). With `fn g(a str, b ?int)` beside them, `g(s, 3)` with a local `s` takes `a str`. An argument whose evaluation fails is still a compile error: `n(10 / K, 3)` with `const K = 0` reports 'Division by zero.'.
* A type for a runtime parameter, also a type parameter that a template passes on: `g(T, 1)` in `fn wrap(%T type)`.

When more than one overload can take the argument, the call is a compile error unless one of them is more specific (`T` is more specific than `?T` and `!T`):
```cy
type Color enum:
    case red
    case blue

fn tag(x int) -> str:
    return 'int'
fn tag(c Color) -> str:
    return 'color'
fn tag(x ?str) -> str:
    return 'str'
fn tag(x ?int) -> str:
    return 'option int'

print(tag(.red))     --> color
print(tag(?int(none)))   --> option int
print(tag(none))
--> error: The call is ambiguous: both `fn tag(?str) -> str` and `fn tag(?int) -> str` match, and neither is more specific. Write `tag(?str(none))` or `tag(?int(none))`.
```
The declaration order does not decide what a call means. Two cases are not ambiguous:
* Overloads that only differ in number types. `float(x)` with an `i32` takes `float`, and the value is the same as through `int`.
* `str` against an integer at a string literal argument. A one-character literal is a string first. So `v['n']` takes the `str` key over the `int` index, and `f('a')` takes `fn f(a str)` over `fn f(a int)` in either declaration order.

An overload that would take the literal as a rune is tried after the others, including inside `?T` and `!T`. So `f('a')` takes `fn f(a ?str)` over `fn f(a int)` or `fn f(a ?int)`, and `bool('1')` is `bool(str)`, which is `false`. The literal is passed as a rune only where no string overload takes it. With both `fn f(a ?str)` and `fn f(a !str)`, `f('a')` is ambiguous.

A compile-time call (`const x = f('a')`) picks the same way among overloads with concrete parameters. An argument that must be wrapped in an option is not an exact match at compile time either. In a `const`, `f('x')` and `k(3)` take `fn f(a str)` and `fn k(a int)` over `fn f(a ?str)` and `fn k(a ?int)`, as at runtime. A constant (`const S = 'abc'`, `const T str = 'x'`) goes to the overload that its literal goes to. A compile-time call is checked for an ambiguous call too: with `fn p(a float)` and `fn p(a ?int)`, `const E = p(1)` is ambiguous like `p(1)`. An argument that both `fn f(a ??str)` and `fn f(a ?str)` take at compile time (`'x'`, a constant `S`, a call `g()` that returns a `str`) is ambiguous when `??str` is declared first. An argument with a call in it (`f(g())`, `f((g()))`, `f(g() + 1)`, `f(-g())`, `f(P{x: g()})`) is evaluated once by the first overload that gets to it, and the other overloads fit its value, so the call runs once whatever the order of the overloads. A template overload infers from the type of that value. Its value is checked for an ambiguous call like that of a call argument: with `fn p(a float)` and `fn p(a ?int)`, `const E = p(n() + 1)` is ambiguous. An argument whose value takes its type from the parameter (`f({g()})`, `f(as g())`, a lambda) is still matched by each overload. An error in a call argument stops the call, also before the overloads are compared. An `if` expression with a call in it (`f(if (ok()) 1 else 2)`) is not checked at compile time.

A literal in parentheses (`f(('a'))`, `f(-1)`) and an `if` expression whose branches are names and literals (`f(if (n > 0) 'a' else 'b')`) are checked and picked like the literal of the first branch. So with `fn p(a float)` and `fn p(a ?int)`, `p(if (c) 1 else 2)` is ambiguous like `p(1)`.

The first declared overload that takes the arguments still decides in these cases:
* A template overload infers the type of the literal's parameter (`fn f(a %T)`, `fn h(a %T, b T)`, a `%N int` parameter), or one of the overloads is a compile-time one (`fn f(a type)`), and no overload takes the literal exactly. Where every overload declares the type of the literal's parameter, a set with templates picks like one without: with `fn v(a %T, b int)` and `fn v(a %T, b str)`, `v(s, 'y')` takes `b str`, and `g(x, 7 / 2)` takes `fn g(a %T, b int)` over `fn g(a %T, b float)`. A pair of templates that differ in `?str` and `!str` is not checked for an ambiguous call: the first declared one is taken.
* A top-level `const` whose call matches an overload exactly. An overload declared after it that nothing has used yet is not checked, because its parameters can name the constant (`const N = f('x')` with `fn f(a ?[N]int)`). In a function body every overload is checked.

An argument that is a call has a type of its own, and is checked by that type. With `fn get() -> int`, `tag2(get())` to `fn tag2(x ?int)` and `fn tag2(x !int)` is ambiguous in either declaration order ('... Write `tag2(?int(get()))` or `tag2(as[!int] get())`.'). A `fn tag2(x int)` beside `?int` takes it exactly. So is an argument with a call in it whose type does not come from the parameter: a call in parentheses, `get() + 1`, `-get()`, `get().x`, `P{x: get()}`. The parameter type widens the operand of `~` and of a `-` inside a larger expression (`-get() * 1000000000`), so such an argument is matched by each overload and not checked.

A call whose type comes from the parameter (`.circle(2.0)`) and an argument that is a lambda, a block or another expression (an `if` expression with a call in a branch) are not checked. The first overload in the declaration order that takes them is used.

When no overload takes the arguments, the call reports the error of the overload that got the furthest through the arguments. If several got as far, it is the error of the first declared one among those. For a literal, that is the error of that overload alone, such as '`none` needs a `?T` type here, found `Int`.' A closure that is passed to overloads that only take a function pointer reports 'Expected argument `fn(int) -> int`, found `Func[fn(int) -> int]`, when calling `fn m(int, fn(int) -> int) -> int`. The lambda captures `k`, so it is a closure, which `fn(int) -> int` cannot hold. ...'

Overloads must differ in their parameter types. Declaring two functions with the same parameters and only a different return type is a compile error.

## Parameter groups.
When multiple parameters share the same type they can be declared together in a sequence:
```cy
fn sum(a, b, c int) -> int:
    return a + b + c
```

## Named parameters.
Cyber has no named arguments and no default parameter values. A call passes its arguments by position. `f(3, b: 1)` and Python's `f(3, b=1)` are the error 'Cyber has no named arguments. Pass `b` by position. ...'

A function with optional settings takes them in a struct whose fields have [default values](#default-field-values). The parameter gives the type, so the call writes a struct literal without the type name, with only the settings it changes, in any order. An [overload](#function-overloading) without the struct gives the defaults:
```cy
type Options:
    width int = 0
    fill  str = ' '

fn pad(s str, opts Options) -> str:
    out := s
    while out.len() < opts.width:
        out = opts.fill + out
    return out

fn pad(s str) -> str:
    return pad(s, {})

print(pad('7', {width: 3, fill: '0'}))  --> 007
print(pad('7', {fill: '0', width: 3}))  --> 007
print(pad('7'))                         --> 7
```

The standard modules take settings this way: `http.get(url, {timeout: time.seconds(10)})`, `n.fmt(.dec, {sep: ','})`, `redis.pool(url, {size: 20})`. A new field with a default value does not break the calls that leave it out. A value that every call must give stays a parameter. When two parameters of the same type are easy to swap, as in `transfer(from, to)`, give them different types with [newtypes](#newtypes).

## Function values.
Functions can be assigned to variables or passed around as values:
```cy
-- Assigning to a local variable.
bar := dist

-- Passing `dist` as an argument.
print(sq_dist(dist, 30))

type DistFn = fn(float, float, float, float) -> float
fn sq_dist(dist DistFn, size float) -> float:
    return dist(0, 0, size, size) 

fn dist(x0, y0, x1, y1 float) -> float:
    dx := x0 - x1
    dy := y0 - y1
    return math.sqrt(dx**2 + dy**2)    
```

### Lambdas.
A lambda is an anonymous function that can only be referenced as a function value:
```cy
add := fn(a, b int) -> int:
    return a + b
```

### Inferred lambdas.
Inferred lambdas are declared with the capture clause `|_|` followed by the function body expression. The parameter and return types are inferred from the target function type:
```cy
-- Lambda without any parameters.
do(|_| print('hello'))

-- Lambda with a single parameter.
filter(|word| word.upper())

-- Lambda with multiple parameters.
symbol_name(|word, prefix| prefix + word.upper())

-- Assigning a lambda.
app.on_update = |delta_ms| update_physics(delta_ms)
```
The lambda must declare as many parameters as the function type. `apply(|a, b| a)` for `f fn(int) -> int` reports 'Expected a lambda with `1` parameter(s) for `fn(int) -> int`, found `2`.'

A blockless statement can contain one lambda whose function body continues in a new block:
```cy
queue_task(.high_priority, |_|):
    print('My important task.')
    do_stuff()
```

### Closures.
A lambda can use the local variables of the function that declares it. It captures them and becomes a closure.

A local of a value type is copied when the lambda is created. The lambda keeps that copy, so it does not see a later change to the local:
```cy
limit := 10
over := fn(x int) -> bool => x > limit
limit = 100
print(over(50))     --> true
```

> _Background._ Capture by copy keeps the value from the moment the lambda was created, like a `[=]` capture in C++ or a `move` closure in Rust. It avoids the late binding of Python, where the closures made in a loop all see the last value of the loop variable. Assigning to a captured copy is an error, so that nobody expects the outer variable to change.

Each lambda that is created in a loop keeps the value of its own round:
```cy
var fs []Func[fn() -> int] = {}
for 0..3 |i|:
    fs += fn() -> int => i * 10
print(fs[2]())     --> 20
```

A closure with copies can leave the function that created it:
```cy
fn adder(n int) -> Func[fn(int) -> int]:
    return |x| x + n

add3 := adder(3)
print(add3(4))     --> 7
```

The copy is made like any other [copy](#copy-semantics) of the type. A `str` or a number is copied as it is, and a struct is copied field by field. A slice `[]T` shares the elements with the local but keeps its own length.

Assigning to a copied local, or to a part of it, in the lambda is a compile error, since it would not change the local outside:
```cy
count := 0
inc := fn():
    count += 1
--> error: Cannot assign to `count` in the lambda. The lambda keeps a copy of it from when it was created. Declare it with `^T` to share it with the lambda.
```

You can call a method that changes its receiver on the copy (`acc.add(x)`, `xs.append(x)`), and you can pass the copy as `&&acc`. This changes the copy of the lambda, not the local outside. The lambda keeps the change between calls.

To share a variable with the lambda, declare it with the reference type `^T`. The lambda captures the reference, and both see the changes:
```cy
count := ^0
inc := fn():
    count.* += 1
inc()
inc()
print(count.*)     --> 2
```

The lambda keeps its own copy of the reference, as it keeps a copy of a value. So it can change the value that both share (`count.* = v`, `p.x = v` of `p ^P`), but not the local itself. Assigning another reference to the local, or borrowing the variable itself (`&count`, `&&count`), is a compile error:
```cy
fn rd(p &^int) -> int:
    return p.*.*

count := ^0
f := fn() -> int:
    count = ^5
    return rd(&count)
--> error: Cannot assign to `count` in the lambda. The lambda keeps its own copy of the reference `count`, so the assignment would not change the local outside. Change the value that both share instead: `count.* = v`.
```

The error for the borrow is 'Cannot borrow `count` itself in the lambda: it is the lambda's own copy of the reference. Borrow what it points to (`&count.*`), or copy it into a local first (`m := count`, then `&m`).'

The same holds for a captured borrow `b &T`: `b.* = v` changes the place that it borrows, but assigning another borrow to `b`, or borrowing `b` itself, is a compile error.

A [`NoCopy`](#copy-semantics) value (such as a `Map`) or a value that holds borrows cannot be copied. Borrow it before the lambda and capture the borrow, or declare it with `^T`:
```cy
counts := Map[str, int]{app: 7}
f := fn() -> int => counts['app']
--> error: A lambda captures a copy of a local, but `counts` of the type `Map[str, int]` cannot be copied (`NoCopy`). Declare it with `^T`, or borrow it before the lambda (`b := &counts`) and use `b` in the lambda.
```

A closure that captures a borrow `&T` becomes a pinned closure of the type `OpaqueFunc[F]`:
```cy
a := 1
b := &a
f := fn() -> int:
    return b.* + 2
print(f())     --> 3
```
A pinned closure can also keep copies of other locals, but only of those among its first 32 captures.

A lambda cannot capture a borrow of a global that manages memory or of a place behind a reference (`g := &G`, `xs := &h.xs` of `h ^H`). Such a borrow is checked while the program runs, but only until the last use of the local. The lambda cannot capture the local even after it was given another borrow (`gg = &d`). The error is 'A lambda cannot capture `g`, which borrows a place that a global or a reference holds. The place is checked only until the last use of `g`, but the lambda can run after it. Borrow the place inside the lambda.'

Only the locals of the function right above the lambda are captured. A function that is declared with `fn name()` captures nothing.

A closure that captures copies or references `^T` has the type `Func[F]`. The [function union types](#function-union-types) take it.

A closure that captures another closure of the type `Func[F]` keeps a reference to it, like a `^T`. It is a `Func[F]` too, so a function can build a closure from closures and return it:
```cy
type F = Func[fn(int) -> int]

fn compose(f F, g F) -> F:
    return |x| g(f(x))

print(compose(|x| x + 1, |x| x * 10)(2))     --> 30
```

A closure that captures an `OpaqueFunc[F]` (a borrow container) is a pinned closure.

A pinned closure keeps its captured values without a reference, so it is a [borrow container](#scope-parameter):
* It cannot outlive the locals that it captures.
* It is returned only through a `scope` return type.
* It cannot be lifted with `^` or stored in a global.

```cy
type F = fn() -> int

fn make() -> OpaqueFunc[F]:
    x := 42
    b := &x
    return fn() -> int => b.* + 1
--> error: Returning a borrow container requires a `scope` modifier.
```

### Function pointer types.
A function pointer type is denoted as `fn(P1, P2, ...) -> R` where `P`s are parameter types and `R` is the return type. Without `-> R` the function returns `void`. It can be written wherever a type is expected: a parameter, a return type, a field, a variable, a type argument and a trait method:
```cy
fn apply(x int, f fn(int) -> int) -> int:
    return f(x)

fn make() -> fn(int) -> int:
    return |x| x * 2

type Button:
    on_click fn(str)

var ops []fn(int) -> int = {make(), |x| x + 1}
print(apply(3, ops[0]))    --> 6
```

A type alias gives a function pointer type a name. The alias and the inline form are the same type:
```cy
type AddFn = fn(int, int) -> int

var a AddFn = |a, b| a + b
var b fn(int, int) -> int = a
```

Function pointer types can include optional parameter names.
If one parameter has a name, the other parameters must also have names.
Parameter names do not alter the function signature and only serve as documentation:
```cy
type AddFn = fn(a int, b int) -> int
```

Functions and lambdas (excluding closures) can be assigned to a function pointer type:
```cy
fn add(a, b int) -> int:
    return a + b

var func fn(int, int) -> int = add
func = |a, b| a + b + 123
```

A closure does not fit a function pointer type. The error names the local that the lambda captures and the type to use instead, a [function union type](#function-union-types):
```cy
n := 3
var f fn(int) -> int = |x| x + n
--> error: Expected type `fn(int) -> int`, found `Func[fn(int) -> int]`. The lambda captures `n`, so it is a closure, which `fn(int) -> int` cannot hold. Use the type `Func[fn(int) -> int]` to hold it.
```

For a parameter, the error suggests `Func[F]`, or `&OpaqueFunc[F]` when the function only calls the parameter. A lambda that captures a borrow is a pinned closure, which only `&OpaqueFunc[F]` takes.

The return type of a function type takes everything to its right, and a prefix (`?`, `!`, `[]`, `^`, `&`) takes the whole function type after it. Use parentheses for the other reading:
```cy
fn(int) -> fn(int) -> int      -- Returns a function: `fn(int) -> (fn(int) -> int)`.
?fn() -> int                   -- An optional function: `?(fn() -> int)`.
fn() -> ?int                   -- A function that returns an optional `int`.
!fn() -> int                   -- A function or an error: `!(fn() -> int)`.
[]fn(int) -> int               -- A slice of functions.
```

In a signature, the `-> R` inside the parentheses of the parameters belongs to the parameter and the one after `)` belongs to the function. The `:` that begins a body is never part of a type:
```cy
fn compose(f fn(int) -> int, g fn(int) -> int) -> fn(int) -> int:
    return f
```

Where an expression is expected, `fn(...)` is a [lambda](#lambdas) and must be followed by `:` or `=>`. It is read as a type only when `)`, `]`, `,` or `}` follows the signature. This is the case for a type argument (`Func[fn(int) -> int]`, `Map[str, fn(int) -> int]{}`). `f := fn(a int) -> int` with nothing after it reports 'Expected `:`.' After a type prefix and in the positions listed above, `fn(...)` is always a type.

An inline function type can use the template parameters of its function that are known from the earlier arguments. It can also declare a new one (`f fn(T) -> %U`), which is inferred from the function or the lambda that is passed. See [infer parameter](#infer-parameter).
```cy
fn filter(items []%T, f fn(T) -> bool) -> []T:
    out := []T{}
    for items |it|:
        if f(it):
            out += it
    return out

print(filter([]float{1, 4, 5}, |x| x > 3.0))    --> {4.0, 5.0}
```

### Function union types.
A function union type is denoted as `Func[FN]` where `FN` is a function pointer type.

It can hold closures in addition to functions and lambdas:
```cy
c := ^5

var func Func[fn(int, int) -> int] = |a, b| a + b + c.*
func(10, 20)       --> 35
```

An option `?Func[FN]` takes them too, as an optional callback in a field: a function, a lambda or a closure becomes the `Func[FN]` and then the payload, like a value of `?T`:
```cy
fn twice(x int) -> int:
    return x * 2

type Hooks:
    on_value ?Func[fn(int) -> int] = none

h := Hooks{on_value: twice}
print(h.on_value.?(4))    --> 8
```

A parameter of type `&OpaqueFunc[FN]` (such as the `less` function of `sort`) takes a function, a lambda, or any closure. The function is called through the borrow like a function value: `less(a, b)` is `less.*(a, b)`. A closure that is passed this way is borrowed, so it cannot be moved away or passed as `&&f` while the borrow is alive. A `Map` is `NoCopy`, so borrow it before a comparator uses it:
```cy
weights := []int{30, 10, 20}
order := []int{0, 1, 2}
order.sort(|a, b| weights[a] < weights[b])    -- {1, 2, 0}

counts := Map[str, int]{app: 7, db: 8, web: 23}
c := &counts
names := counts.keys()
names.sort(|a, b| c[a] > c[b])    -- {'web', 'db', 'app'}
```

`sort_by_key` takes a function that returns the key of an element, and sorts in ascending order of the keys. The key type needs a `<` operator. The function is called once for each element, and elements with the same key keep their order. For descending order, negate the key or call `reverse()` afterwards. `reverse()` also reverses the elements with the same key:
```cy
type Count struct:
    name str
    n    int

cs := []Count{{name: 'db', n: 8}, {name: 'app', n: 7}, {name: 'web', n: 23}}
cs.sort_by_key(|c| c.n)        -- app, db, web
cs.sort_by_key(|c| -c.n)       -- web, db, app
cs.sort_by_key(|c| c.name)     -- app, db, web
```

## Function calls.
Functions can be called with arguments wrapped in parentheses:
```cy
d := dist(100, 100, 200, 200)
```

## Function templates.
Function declarations become function templates if they have template parameters:
```cy
fn add[T Any](a T, b T) -> T:
    return a + b
```

The function template can then be expanded to a function:
```cy
add_int := add[int]
print(add_int(1, 2))    --> 3
print(add[float](1, 2)) --> 3.0
```

The expanded function can also be called at compile time:
```cy
fn square[T Any](n T) -> T:
    return n * n

const Area = square[int](4)
print(Area)             --> 16
```

A call does not infer the template parameters from the arguments. To infer them, declare them in the parameter types with `%` (see [Infer parameter](#infer-parameter)):
```cy
add(1, 2)    --> CompileError: `add` is a function template, so a call does not infer its template parameters. Give them, `add[int](...)`, or declare them in the parameter types with `%`, `fn add(x %T)`.
```

### Generic functions.
When a function's signature contains embedded template parameters `%`, it becomes a generic function:
```cy
fn add(%T type, a T, b T) -> T:
    return a + b
```

Generic functions automatically expand to a function when invoked.
The template parameter(s) are used to generate the appropriate function:
```cy
print(add(int, 1, 2))   --> 3
print(add(float, 1, 2)) --> 3.0
```

Invoking the function again with the same template parameter(s) uses the same generated function. The generated function is always memoized from the template parameters.

Because the template parameters key the generated functions, a template parameter can be a type, an integer, a `bool`, an enum, or an `EvalStr`. `fn h(%S str)`, `%F float` and `%N ?int` are 'Unsupported compile-time parameter type `str`. ...' at the declaration, and so is a type that depends on another parameter (`fn h(%T type, %V T)`) at a call with `str`. Use `%S EvalStr` for a compile-time string.

A function value parameter can use the type parameter, so a lambda is checked against the type argument:
```cy
fn power[T Any](base T, exp int, mul Func[fn(T, T) -> T]) -> T:
    res := base
    for 1..exp:
        res = mul(res, base)
    return res

print(power[int](3, 4, |x, y| x * y % 50))   --> 31
print(power[str]('ab', 3, |x, y| x + y))     --> ababab
```

### Infer parameter.
When a template parameter is declared in a type specifier, it is inferred from the type of the call argument:
```cy
fn add(a %T, b T) -> T:
    return a + b

print(add(1, 2))        --> 3
print(add(1.0, 2.0))    --> 3.0
```

Read `%T` as a blank named `T`. The `%{x}` in a string is a blank that a value fills, and the `%T` in a signature is a blank that the type of the argument fills. The `%` is written once, where the blank is declared. After that, a plain `T` means what went into it:
```cy
fn first_or(xs []%T, default T) -> T:
    if xs.len() == 0: return default
    return xs[0]

print(first_or([]int{7, 8}, 0))     --> 7
print(first_or([]str{}, 'none'))    --> none
```
`[]%T` against a `[]int` leaves `int` for the blank, so `default` and the result are `int` too.

Nested template parameters can also be inferred:
```cy
fn set(m Map[%K, %V], key K, val V):
    m[key] = val
```

A value for an option parameter `?%T` binds `T` from its own type and is wrapped, as it is for a `?int` parameter. So a recursive function over a linked structure can take both a node and the field that may be `none`:
```cy
fn count(n ?^Node[%T]) -> int:
    node := n ?else return 0
    return 1 + count(node.next)

print(count(first))        -- `first` is a `^Node[str]`.
```
An overloaded function takes only an option for `?%T`, so `shape({1, 2})` still picks `fn shape(x []%T)` over `fn shape(x ?%T)`.

The arguments of a call are matched from left to right. A parameter type can use the template parameters that the arguments before it bound and declare new ones at the same time:
```cy
type Pair[T Any, U Any]:
    a T
    b U

fn second(x %T, p Pair[T, %U]) -> U:
    return p.b

print(second(1, Pair[int, str]{a: 1, b: 'x'}))    --> x
```
The parts of the type that are already known must match the argument: `second(1, Pair[str, str]{a: 'a', b: 'x'})` reports 'Expected type `Pair[int, str]`, found `Pair[str, str]`.'

A template parameter that is declared in a function type is inferred from the function that is passed. The parameter types and the return type of the function type are matched with those of the function:
```cy
fn map(items []%T, f fn(T) -> %U) -> []U:
    out := []U{}
    for items |it|:
        out += f(it)
    return out

fn name(x float) -> str:
    return 'v%{x}'

print(map([]float{1, 2}, name))                 --> {'v1.0', 'v2.0'}
print(map([]int{1, 2}, fn(x int) => x * 2))     --> {2, 4}
print(map([]int{1, 2}, |x| 'n%{x}'))            --> {'n1', 'n2'}
```
In the first call, `T` is bound to `float` by the first argument, so the function must take a `float`. `U` is bound to `str`, the return type of `name`. `map([]int{1, 2}, name)` reports 'Expected type `fn(int) -> str`, found `fn(float) -> str`.'

The function type can declare a parameter anywhere in its signature (`fn(%A, %B) -> %C`, `fn(T) -> []%U`, `fn(T) -> ?%U`, `fn(T) -> !%U`). It can be written in three ways:
* Inline.
* As a type alias template (`f MapFn[T, %U]` for `type MapFn[A Any, B Any] = fn(A) -> B`).
* As the argument of a function union (`f Func[fn(T) -> %U]`, `f &OpaqueFunc[fn(T) -> %U]`), which also takes a closure.

This works the same for a method (`fn (&Box[]) map(f fn(T) -> %U) -> Box[U]`).

An inferred lambda (`|x| expr`) has no types of its own. Its parameters are typed from the function type, and the template parameters in the return type are then inferred from the type of its body. So every template parameter in the parameter types of the function type must be bound by an argument before the lambda:
```cy
fn rmap(f fn(%T) -> %U, items []T) -> []U:
    out := []U{}
    for items |it|:
        out += f(it)
    return out

fn name(x float) -> str:
    return 'v%{x}'

print(rmap(name, []float{1, 2}))                    --> {'v1.0', 'v2.0'}
print(rmap(fn(x int) => x + 1, []int{1, 2}))        --> {2, 3}
print(rmap(|x| x + 1, []int{1, 2}))
--> error: Cannot infer the template parameter `T` from the lambda for `f`. The arguments before the lambda must give the type of the lambda parameter `x`. Declare the types of the lambda (`fn(x T) -> U: ...`), or declare `%T type` as its own parameter and pass the type in the call.
```
A function or a lambda with declared types (`fn(x int) => x + 1`) binds `T` itself, so it can come first. Declare the function parameter after the parameters that its lambda depends on, like `map` above.

An inferred lambda with a block binds the result type from its `return` values. The type of the first value is the result type, and the other values must have it. A block without a value returns `void`. These values are special:
* A `return none` with another value makes it `?U`.
* A `return error.X` or a `!` that leaves the lambda makes it `!U`.
* A `!T` value after a `T` value makes it `!T`.
* A value of the type `never` (`return panic(...)`) does not set it.

Since the first value decides, a first `return parse(s)` that returns `ParseError!int` keeps that error set. A later `!` with another error set does not fit it.

A block that can reach its end needs a `return` there ('A path through this function ends without a `return`. Return a value on every path.'):
```cy
names := map([]int{1, 2, 3}, |x|):
    if x == 2:
        return 'two'
    return 'n%{x}'
print(names)                                        --> {'n1', 'two', 'n3'}
```
A value that has no type without a target (`{...}`, `.name`, `none` alone) does not bind the result type. When no `return` has another value, the call reports 'Cannot infer the result type of the lambda. Its `return` values (`none`, `{...}`, `.name`) need a target type. Declare the types of the lambda (`fn(x T) -> U:`).'

When the function type declares `!%U` or `?%U` inline, a plain `U` becomes `!U` or `?U`. This holds for an expression lambda too: `try_run(|_| 6)` for `op fn() -> !%T` binds `T` to `int`. A lambda that only returns errors is `!void`. A plain `U` is not changed in these cases:
* Among [overloads](#function-overloading). There the lambda has the form of the parameter itself, or the call goes on to the next overload.
* For a closed `E!%U`.
* For a type alias of the function type.

When no argument binds a template parameter, the call reports 'Cannot infer the template parameter `U` from the argument for `f`. Declare it as its own parameter (`%U type`) and pass the type in the call.' A parameter inside a computed size (`fn(T) -> [%N + 1]T`) is never bound by an argument and reports the same.

An explicit parameter is always an alternative to inference:
```cy
fn convert(%U type, items []%T, f fn(T) -> U) -> []U:
    out := []U{}
    for items |it|:
        out += f(it)
    return out

print(convert(str, []float{1, 2}, |x| 'v%{x}'))   --> {'v1.0', 'v2.0'}
```
The function type can name the explicit parameter in its result type alone (`op fn() -> T`, `op &OpaqueFunc[fn() -> T]`): `run(int, |_| 3)` gives the lambda the type `fn() -> int`.

A template parameter is declared once. `fn two(a %T, b %T) -> T` reports 'The template parameter `T` is already declared. Write `T` without `%` to use it.'

Among [overloads](#function-overloading), a function that infers template parameters is tried only after the overloads that match the arguments exactly.

An inferred lambda (`|x| expr`, or `|x|` with a block) does not match an overload when its body does not have the result type of the function parameter. This is the same as for a named function with another result type. The call goes on to the next overload:
```cy
fn conv(x int, f fn(int) -> str) -> str:
    return f(x)

fn conv(x %T, f fn(T) -> %U) -> U:
    return f(x)

print(conv(1, |x| 'v%{x}'))    --> v1
print(conv(1, |x| x + 1))      --> 2
```
The body does not have the result type when:
* The type of an expression body is another type, or a literal in it cannot be made for the result type (`{1, 2}` for `str`).
* A branch of an `if` expression that is the body has another type. The same goes for a `return` with a `switch` expression.
* A `return` in a block has another type, or the block needs a `return` and reaches its end without one. For a parameter that infers the result type (`f fn(T) -> %U`), the type is the one that the first `return` value of the block gives.
* A `!` leaves the lambda and the result type is not a `!T` or `error`.

```cy
fn pick(x int, f fn(int) -> str) -> str:
    return 'str %{f(x)}'

fn pick(x int, f fn(int) -> int) -> str:
    return 'int %{f(x)}'

print(pick(1, |x| if (x > 0) x else 0))    --> int 1

r := pick(5, |x|):
    if x > 3:
        return 'big'
    return 'small'
print(r)                                   --> str big
```
An overload that infers template parameters is compared the same way when its function parameter declares the result type (`f fn(T) -> str`), even when it is declared before another overload.

An overload that infers template parameters also does not match, and the call goes on to the next one, when:
* An argument does not have the type of its parameter (`2` for `y str`).
* The type of an argument does not have the form that the parameter declares. Examples are a function or a lambda that returns `float` for `f fn(T) -> ?%U` (the same goes for `!%U`, `[]%U` and `Map[%K, int]`), and a closure for `f fn(T) -> %U`.
* The lambda has another number of parameters than the function type.
* The argument of a template parameter is a compile-time value of another type (`'ab'` for `%T type` or `%N int`). An argument that cannot be evaluated at compile time, like a local, a lambda or a `{...}` literal, is an error there and does not go on to the next overload. A local is '`n` is a local, so its value is not known at compile time.'

```cy
fn opt(x %T, f fn(T) -> ?%U) -> str:
    return 'option'

fn opt(x float, f fn(float) -> float) -> str:
    return 'float'

fn some(x int) -> ?int:
    return x

print(opt(1, some))           --> option
print(opt(1, |x| x / 2))      --> float
```

When no overload takes the arguments, the call reports the error of the overload that came closest, as if it were the only one. Examples are 'Expected type `str`, found `int`.' at the branch or `return` of a lambda, 'Expected type `fn(int) -> ?float`, found `fn(int) -> float`.' for a named function that returns `float` where only the first `opt` is declared, and 'Expected type `str`, found `bool`.' Any other error in an argument, like an undeclared name in the body of a lambda, is reported right away.

Two overloads that infer template parameters can differ in nothing but the form of a parameter type: `fn f(x ?%T)`, `fn f(x []%T)` and `fn f(x %T)` are three overloads, and so are `f fn(T) -> ?%U` and `f fn(T) -> []%U`. Overloads whose parameter types are written the same way, apart from the names of the infer parameters (`fn f(x []%T)` and `fn f(y []%U)`), report '`f` has already been declared with the same function signature.'

A type argument (`make(int, 1)`) goes on to an overload that takes a `%T type`. A compile-time call (`const a = f(3)`) goes on to the next overload the same way as a runtime call.

When the arguments fit more than one overload that infers template parameters, the overload whose parameters are the narrower form wins. This holds whatever the declaration order, including for a call at compile time:
* `?%T` wins over `%T`.
* `?[]%T` wins over both.
* `Future[%E!%T]` wins over `Future[%T]`.
* `f fn(T) -> ?%U` wins over `f fn(T) -> %U`.

```cy
fn show(x %T) -> str:
    return 'any'
fn show(x ?%T) -> str:
    return 'option'

print(show(?int(1)))   --> option
print(show(1))         --> any
```

A form is narrower when it is the other with an infer parameter written as a form that infers too (`?%T` for `%T`). A particular type in its place (`fn(T) -> float` beside `fn(T) -> %U`, or `?T`) is not narrower, because it can take an argument through an implicit conversion that the wider form takes as it is. The declaration order decides between them, as for other overloads. Two forms of which neither is narrower (`(x ?%T, y %U)` and `(x %T, y ?%U)` with two options) are tried in the declaration order.

An infer parameter is declared in a parameter type only. `fn f(x int) -> %U` reports '`%U` cannot be declared in a return type. Declare it in a parameter (`%U type`) instead.' `%T` in a function body or outside of a function reports '`%T` can only be declared in the signature of a function.'

# Memory.

<table><tr>
<td valign="top">

* [Structured memory.](#structured-memory)
  * [Value ownership.](#value-ownership)
  * [Copy semantics.](#copy-semantics)
  * [Cloning.](#cloning)
  * [Moving.](#moving)
  * [Borrows.](#borrows)
  * [Exclusive borrows.](#exclusive-borrows)
  * [`self` borrow.](#self-borrow)
  * [`scope` parameter.](#scope-parameter)
  * [`sink` parameter.](#sink-parameter)
  * [Deinitializers.](#deinitializers)
</td><td valign="top">

* [Shared references.](#shared-references)
  * [ARC.](#arc)
  * [Retain optimizations.](#retain-optimizations)
  * [Default allocator.](#default-allocator)
  * [Back references.](#back-references)
  * [Cycle detection.](#cycle-detection)
* [Manual memory.](#manual-memory)
  * [Pointers.](#pointers)
  * [Memory allocations.](#memory-allocations)
</td>
</tr></table>

[^top](#table-of-contents)

Cyber provides memory safety by default through structured memory semantics.
Manual memory is also supported. An embedding host can reject raw pointers in scripts with the `deny_raw_ptrs` compile option.

> _Background._ The model combines two ideas. Ownership and borrows that are checked at compile time, as in Rust, cover a value with one owner. Reference counting, as in Swift, covers a value that is shared with `^T`. There is no garbage collector, so a value is deinitialized at a known place. The borrow rules are looser than those of Rust and there are no lifetime parameters: a `scope` function declares that its result borrows from its parameters. The aim is that a script is safe without spelling out ownership. `move`, `&&T` and `NoCopy` are for the cases that need them.

## Structured memory.
Cyber supports value ownership, borrowing, and deinitializers.
Together they allow a value to be cleaned up automatically during execution, because its lifetime can be determined by analyzing the program's control flow.

This means that memory can be managed automatically without a garbage collector, and that deinitializer logic can be coupled with the value's lifetime.
This prevents memory and state bugs such as:
* Use before init, allocation.
* Use after deinit, invalidation, free.
* Invalid deinit, free. (decoupling value from its deinitializer logic)
* Free before allocated.
* Free with wrong allocator.
* Double free.
* Memory leaks. (forgetting to free)

Structured memory is also performant. It leverages cache locality, and it allows references to stack members and interior heap members, which flattens the memory hierarchy (less object indirection). In some cases, no-alias optimizations can be enabled because the compiler can prove that only one reference points to a value.

### Value ownership.
A value can be any type such as primitives, containers, and even references.

A value created on the stack can only have one owner. The owner is the variable that the value was assigned to, or otherwise a temporary variable. A heap value can have multiple owners as shared references `^T`.

When the last owner goes out of scope (no longer reachable), its value is deinitialized.

At the end of a block, a variable of the block can no longer be accessed, so its value is deinitialized:
```cy
a := 123

-- Deinit `a`.
```
In this case, the deinitialization is effectively a no-op because `a` is a primitive `int` type.

If the value were a `str` (an immutable type backed by a reference counted buffer), the deinitialize logic would release a reference count (-1) on the underlying buffer:
```cy
a := 'hello'

-- Deinit `a`.
-- `a.buf` is released.
-- `a.buf` is freed.
```
The string buffer's reference count reaches 0, so `a` was the last owner that pointed to the buffer. The buffer value is therefore deinitialized (freed from heap memory).

The following initializes a value that holds a system resource:
```cy
a := os.open_file('foo.txt')!

-- Deinit `a`.
-- `a.@deinit()` is called.
-- `a.fd` file handle is closed.
```
In this case, `a` deinitializes by closing the file handle that it owns. `a.close()` closes it earlier, and `a.is_closed()` tells whether it was closed.

Owners can also go out of scope when they are reassigned:
```cy
a := 123

-- Deinit `a`.
a = 234

b := Foo{a: 123}

-- Deinit `b.a`.
b.a = 234
```

Value ownership allows the lifetime of values to be understood from the control flow. 
A value always knows **how** to deinitialize itself as described by its type, and the owner knows **when** to deinitialize the value.

### Copy semantics.
Commonly used data types such as primitives, `str`, `Slice`, and others are copyable.
A copyable type is implicitly copied. The copy can be shallow or deep, depending on how the type is defined:
```cy
a := 123

b := a
-- Bit copy of `int`
```

A composite type is also copyable if all its members are copyable:
```cy
?int       -- Copyable option.

type Foo:  -- Copyable struct.
    a int
    b str
```

A struct is copied field by field. A slice field of the copy therefore shares its elements with the original, as a copy of a slice does ([Sub-slices](#sub-slices)). An element that is written through one is seen through the other. If the copy should change its elements on its own, clone the slice:
```cy
type Matrix:
    cols int
    data []float

fn (&Matrix) copy() -> Matrix:
    return {cols: self.cols, data: self.data.clone()}

a := Matrix{cols: 2, data: {1, 2, 3, 4}}
b := a              -- shares `data`
b.data[0] = 9
print(a.data[0])    --> 9.0
c := a.copy()
c.data[0] = 0
print(a.data[0])    --> 9.0
```

A custom type can also be copyable if it declares a `@copy` method:
```cy
use c

type MyArray:
    ptr Ptr[byte]
    len int

-- Performs deep copy.
fn (&MyArray) @copy() -> Self:
    new_buf := alloc(byte, self.len)
    c.memcpy(new_buf.ptr, self.ptr, self.len)
    return {ptr: new_buf.ptr, len: self.len}
```

A type that implements the `NoCopy` trait prevents implicit copying. Where a copy would be made from a variable or a member of one, the value is [moved](#moving) instead, and the variable cannot be used after that:
```cy
type Foo:
    with NoCopy

    a int

f := Foo{a: 123}

g := f            -- Moves `f` into `g`.
print(f.a)
--> error: `f` was moved at 8:6. Borrow it with `&f` or clone it to use it here.
```

An `Array` can hold elements that are not copyable. The elements are moved into the array, read by borrow and deinitialized once:
```cy
a := Array[Foo]{Foo{a: 1}, Foo{a: 2}}   -- A literal moves its elements.
f := Foo{a: 3}
a << f                                -- A variable is moved.
a[0] = Foo{a: 4}                       -- The old element is deinitialized.

print(a[1].a)       --> 2
r := &a[0]          -- Borrow an element.
for a |&e|:         -- Iterate by borrow.
    print(e.a)

x := a[0]
--> error: Cannot copy `Foo`: the type implements `NoCopy`.
```
The methods of such an array differ from those of other arrays:
* The methods that copy an element, such as `clone`, `last`, `pop`, `contains`, `index` and `join`, do not exist.
* `remove(i)` deinitializes the element instead of returning it.
* `sort(less)`, `sort_by_key(key)` and `reverse` move the elements. `less` and `key` receive borrows (`fn(&T, &T) -> bool`, `fn(&T) -> K`): `a.sort(|x, y| x.a < y.a)`, `a.sort_by_key(|x| x.a)`.
* `sort()` without a function needs a `<` operator that takes borrows (``fn (&Foo) `<`(o &Foo) -> bool``).

All of this applies to an array of arrays too: `Array[Array[int]]{{1}, {2, 3}}`.

A vector of such elements (`[2]Foo`) cannot be copied either. It moves like its elements: after `w := v`, `v` cannot be used.

A type of the program with a `@deinit` and no `@copy` is `NoCopy` too. A copy byte for byte would deinitialize the same resource twice, so it copies only with a `@copy` of its own, and without one it moves as above. A type with such a member (a field, a payload, an element of a vector) is `NoCopy` as well, and a list (`[]T`) or a map cannot hold it, since they copy their elements; an `Array` moves them:
```cy
type Conn:
    fd int

fn (&Conn) @deinit():
    print('close %{self.fd}')

a := Conn{fd: 3}
b := a              -- Moves `a` into `b`. One `@deinit` runs, at the end of `b`.

p := &b
c := p.*
--> error: Cannot copy `Conn`: the type has a `@deinit` and no `@copy`. Move the value with `move`, or give the type a `@copy`.

xs := []Conn{}
--> error: A slice `[]Conn` copies its elements, so the element type `Conn` cannot be `NoCopy`. `Conn` has a `@deinit` and no `@copy`: give it a `@copy`, or use `Array[Conn]`, which moves the elements.
```
A `@copy` that makes a value of its own lets the type be copied again, with one `@deinit` for each copy. The types of core (`[]T`, `Buffer[T]`) copy as they are declared. `cy.VM` and the other types of the builtin modules follow the rule.

Some types such as `Array` disallow copying but can still be [cloned](#cloning) or [moved](#moving).

### Cloning.
Some value types cannot be implicitly copied but can be explicitly cloned. A type that can be cloned provides a `clone` method, such as `Array.clone`:
```cy
a := Array[int]{1, 2, 3}
b := a.clone()
```

A user type declares its own method. There is no builtin `clone` function:
```cy
type Foo:
    a int

fn (&Foo) clone() -> Foo:
    return {a: self.a}
```

### Moving.
Values can be moved, which transfers ownership from one variable to another:
```cy
a := 123
b := move a

print(a)
--> error: `a` was moved at 2:11. Borrow it with `&a` or clone it to use it here.
```

`move` is an explicit operation on any value type. It is not restricted to types that implement `NoCopy`.
Moving a copyable value such as an `int` is allowed and still ends the source variable. So whether a type is copyable
and whether it can be moved are independent: a copyable type can be copied (`b := a`) or moved (`b := move a`), and a
`NoCopy` type can only be moved or [cloned](#cloning).

This differs from Rust, where a `Copy` type is always copied and has no move. Moving a copyable value saves the copy of
a type with a `@copy`. It is also useful in generic code that must handle copyable and `NoCopy` element types with the
same statement (`Array.append` stores its argument with `move val`).

A `^T` or a `str` parameter is lent by the caller ([Passing arguments](#passing-arguments)). Moving it (`move p`)
moves a copy made where it is moved, and the parameter cannot be used after that.

Some types such as `Array` cannot be passed around by default without moving (or cloning) the value. A `NoCopy` value that is read from a variable or a member of one is moved without `move` where a copy would be made (an argument, an initializer, an assignment, a field or an element of a literal):
```cy
a := Array[int]{1, 2, 3}

print(compute_sum(a))   -- Same as `compute_sum(move a)`.
print(a.len())
--> error: `a` was moved at 3:19. Borrow it with `&a` or clone it to use it here.
```
In this case, the `Array` value is moved into the `compute_sum` function, so the callee deinitializes the `Array`, not the callsite. A copyable value is still copied unless `move` is written.

Printing only reads a value. So `print`, `eprint`, `log`, `str(x)` and interpolation borrow a value that cannot be copied instead of moving it:
```cy
m := Map[str, int]{a: 1}
print(m)              --> {'a': 1}
print('%{m} %{m}')    --> {'a': 1} {'a': 1}
m['b'] = 2            -- `m` is still here.
```
To write a function of the same kind, declare it with `#[view]`. An argument for an inferred parameter (`x %T`) is then passed as a borrow when it is a variable or a field that cannot be copied, so `T` is `&Map[str, int]`. A temporary (`print(load())`) is still moved in.

A borrow that a call receives is alive until the call returns, so another argument of the same call cannot move what it borrows. The same holds for the left side of `==` and for a borrow field of a literal:
```cy
fn keep(seen &Map[str, int], log Map[str, int]):
    ...

keep(&m, move m)          -- error
keep(&h.m, move h.m)      -- error
keep(&h.m, move h.k)      -- `h.k` is another field.
p == rebuilt(move p)      -- error
V{r: &m, o: move m}         -- error
l.all.append(move l.cur)  -- the receiver borrows `l.all`, not `l.cur`.
```
The error of the first call is 'Cannot move `m`: `m` is borrowed earlier in the same call or expression, and the borrow is alive until it ends. Clone it, or move it in a statement of its own.'

A later argument cannot grow or clear a list or a map when an earlier argument borrows an element of it, because the element would move:
```cy
two(&xs[0], grow(&&xs))   -- error
```
The error is 'Cannot borrow `xs` exclusively in a call that also borrows `xs[0]`. The call can grow or clear it and move what the borrow points to. Read `xs[0]` into a local first.'

The receiver does not count as an earlier argument here, since its place is found after the arguments: `xs.append(xs.pop().?)` is fine.

A `&Dyn[T]` borrows like the `&T` it was made from: `var d &Dyn[Named] = &p` keeps `p` borrowed while `d` is alive.

A variable is moved in the block that declares it, or in a branch inside that block. A branch is one of these:
* a branch of an `if` statement or expression
* a branch of an `if` unwrap statement
* a case of a `switch` statement or expression

A `begin:` block moves a variable like the block around it.

When a branch moves the variable, the variable is dead after the statement. The branches that do not move it deinitialize it at their end, and so does the implicit `else` when the statement has no `else`. So `@deinit` can run before the end of the block:
```cy
f := open_log()!
if verbose:
    archive(f)          -- Moves `f`.
-- Without `verbose`, `f` is deinitialized here, at the end of the implicit `else`.
print('done')
```
A branch that moves a variable and then assigns to it leaves the variable alive, like a branch that did not move it. A branch can move only a whole variable of an outer block, not a member of it.

A loop body can move a variable that is declared outside the loop in two cases: the body then leaves the loop with `return` or `break`, or it assigns to the variable again before the next iteration:
```cy
buf := Array[int]{}
for items |it|:
    if it.last:
        send(buf)       -- Moves `buf`.
        break
    buf << it.value
-- `buf` is dead here. When the loop ends without that `break`, `buf` is deinitialized at the end of the loop.
```
After a `break` that follows a move, the variable is dead after the loop. The other ways out of the loop (its end, a `break` that moved nothing, a `break` that moved other variables) deinitialize it.

A body that goes on to the next iteration after the move is an error at the move, because the next iteration reads the variable: 'Cannot move `f` here: it is declared outside the loop, and the next iteration reads it. A loop body can move it where it then leaves the loop with `break` or `return`, or gives it a value again. Borrow it with `&f`.'

The condition of a `while` loop is evaluated before every iteration, so it cannot move a variable that is declared outside the loop. The option of `while opt |v|:` cannot do it either, because the first iteration would move a `NoCopy` option that is in a variable. The error is 'Cannot move `x` in the condition of a `while` loop: it is declared outside the loop, and the condition is evaluated before every iteration. Borrow it with `&x`, or write `while:` and move it in the body where the body then leaves the loop with `break` or `return`.'

The each variable and the index of a `for` loop belong to one iteration. The body can move them:
```cy
for names |name|:
    keep(move name)
```

The body of a `try` statement and its `else` block can move a variable of an outer block too. A variable that the body moved before a `!` that can fail is dead in the `else` block.

A variable that was moved on either way through the statement is dead after the statement. The ways that did not move it deinitialize it: a failing `!` does so before it leaves the body, and the body or the `else` block does so at its end.
```cy
buf := Array[int]{}
try:
    n := read_into(&&buf)!      -- When this fails, `buf` is deinitialized before the `else` block runs.
    send(buf)                   -- Moves `buf`.
    flush()!
else |err|:
    print(err)                  -- `buf` is dead here.
-- `buf` is dead here.
```

The body of a `scope` block moves a variable in the same way as the body of a `try` statement: a `!` that fails before the move deinitializes the variable, and after the block the variable is dead. The name of the block itself cannot be moved ('Cannot move `s`: it is the scope of a `scope` block, which joins its fibers at the end of the block. Borrow it with `&&s`.'). A variable that a fiber of the block borrows is borrowed until the block ends.

An assignment gives a moved variable a value again. The right side can move the variable that the statement assigns. A loop body or any other block can do this too, because the variable is alive when the statement ends:
```cy
acc := Array[int]{}
for 0..3 |i|:
    acc = step(acc, i)      -- Moves `acc` into `step` and assigns the result. No value is deinitialized.

take(acc)
acc = Array[int]{}          -- `acc` was moved, so there is no old value to deinitialize.
```
A variable that was moved before the statement can get a value in the block that declares it, or in the block that moved it (a branch or a loop body that moves a variable and then assigns to it). In another block the paths would differ, so the assignment is the error 'Cannot assign to `acc` here. It was moved at 5:6 and is declared in an outer block. Assign to it in the block that declares it, or declare a new variable.'

A right side that moved a variable of an outer block cannot leave the statement with `break`, with `continue`, or with a failing `!` inside a `try` block ('Cannot leave the assignment to `acc` here: ...'), since the variable would be read after that. It can leave with `return`.

In the REPL, a top level variable that was moved is declared again with `:=`, not assigned.

These parts always run, so they move a variable like a statement of the block:
* the condition of an `if` statement or expression (`if take(f) > 0:`) and the option of an `if` unwrap statement
* the option of `?else` (`o ?else default` moves a `NoCopy` option out of `o`)
* the left operand of `and` and `or` (`ok := take(f) and ready`)

A part of an expression that is evaluated conditionally does not move a variable. The right operand of `and` and `or`, and the default and the block of `?else` and `!else` report 'Cannot move `f` inside an `and` expression: a part of the expression is evaluated conditionally. Borrow it with `&f`, or move it to a variable in a statement before this one.'

The condition of an `else` branch reports 'Cannot move `f` in the condition of an `else` branch: the condition is evaluated conditionally. Move it inside the branch, or borrow it with `&f`.'

A value can be moved partially, so that only a subset of its members is moved:
```cy
type Foo:
    a int
    b str

f := Foo{a: 123, b: 'abc'}
b := move f.b
print(f.a)
--> 123
```
The remaining members stay accessible and are deinitialized when the variable goes out of scope. A moved member cannot be accessed again ('This member was moved and is no longer alive.').
Members of a nested struct member can be moved one by one as long as the nested type has no custom `@deinit`:
```cy
type Inner:
    s str
    t str
type Outer:
    inner Inner
    x str

o := Outer{inner: Inner{s: 's', t: 't'}, x: 'x'}
s := move o.inner.s
print(o.inner.t)     -- Ok. Sibling member is still alive.
```
A type with a custom `@deinit` is moved as a whole. Moving one of its members is a compile error, since the type cannot be partially deinitialized:
```cy
type Res:
    name str
fn (&Res) @deinit():
    pass
type Pair:
    a Res
    b Res

p := Pair{a: Res{name: 'a'}, b: Res{name: 'b'}}
a := move p.a           -- Ok.
n := move p.b.name
--> error: Cannot move a member out of `Res`. The type has a custom `@deinit`.
```
A partially moved value cannot be used as a whole. Copying it, borrowing it, or moving it is a compile error until it is reassigned (in the same block):
```cy
f := Foo{a: 123, b: 'abc'}
b := move f.b
g := f
--> error: Cannot copy a partially moved value.
peek(&f)
--> error: Cannot borrow a partially moved value.
h := move f
--> error: Cannot move a partially moved value.
f = Foo{a: 1, b: 'x'}     -- Ok. `f` is whole again.
```
The same holds for a nested member whose own member was moved: after `s := move o.inner.s`, `move o.inner` is 'Cannot move a partially moved value.' A member that is moved whole is a whole value, also when other members of the variable were moved before: `x := move p.a`, then `n := (move p.b).name` or `peek(&(move p.b))`.
A member is moved out of the variable that owns the value. Through a borrow the value belongs to another variable, so its members stay where they are:
```cy
fn take(f &&Foo) -> str:
    return move f.b
--> error: Cannot move a member from a borrow. Move it from the variable that owns the value.
```
The payload of a choice or an option moves whole. A member of a payload cannot be moved: `move t.!pair.a` is the error 'Cannot move a member out of the payload of a choice or an option. Move the whole payload, or copy the member.' Write `p := move t.!pair`, then use `p.a`.

A moved member is a value like the result of a call, not a place in its variable. A use that reads part of it (`(move p.a).name`, `(move w.o).?`, an argument `&(move p.a)`) destructs it after the read. A borrow of it cannot be kept in a local: `r := &(move p.a)` is the error 'Cannot borrow a temporary value.'

Assigning to a moved member revives that member. The old value is not deinitialized since it belongs to its new owner. Once every member is alive again, the value can be used as a whole:
```cy
f := Foo{a: 123, b: 'abc'}
b := move f.b
f.b = 'xyz'             -- Ok. `f.b` is alive again.
h := move f             -- Ok. `f` is whole again.
```
A member can only be revived in the block that declared the variable. This way the state at the end of the block is known without runtime flags:
```cy
f := Foo{a: 123, b: 'abc'}
b := move f.b
if cond:
    f.b = 'xyz'
--> error: A moved member can only be assigned in the block that declares its variable.
```
When a nested struct member is reassigned while some of its members are moved out, only the members that are still alive
are deinitialized.

`h := move f` is rejected rather than moving the remaining members, because a value of type `Foo` promises that all of
its members are alive. If `h` received a `Foo` without `b`, that promise would be broken for every function that `h` is
passed to and every container that it is stored in, and the compiler would have to track the missing member at runtime.
Filling the hole with a default value is not done either, since it would construct a value that the program never wrote.

The partial state belongs to the variable `f` alone and never leaves it. To move the whole value, make it whole first by
reassigning it.

### Borrows.
A borrow is a safe reference to a value that something else owns. The owner stays responsible for freeing and deinitializing the value, so a borrow, unlike an unsafe pointer, never has to. A borrow always points to an active value, because it can never escape the stack or outlive the value.

A borrow grants **mutability**, or read/write access, to the value. **Multiple** borrows can be alive at once, as long as no exclusive borrow is alive at the same time.

A borrow type is written `&T`, where `T` is the type that the borrow points to. The `&` operator borrows a value:
```cy
a := 123
ref := &a
ref.* = 234

print(a)
--> 234

inc(&a)
print(a)
--> 235

fn inc(a &int):
    a.* = a.* + 1
```

A borrow cannot outlive the value that it references:
```cy
a := 123
ref := &a
if true:
    b := 234
    ref = &b
    --> error: `ref` cannot outlive `b`.
```

How long a borrow lives depends on where it is kept:
* A borrow that is only passed as an argument or used inside an expression ends with its statement.
* A borrow stored in a local variable lives until the last statement of its block that names the variable. When that statement is a loop or an `if`, the borrow lives through all of it.
* A local whose type has a destructor keeps its borrow until the end of the block, where the destructor runs. Examples are a struct that holds a borrow and a managed field, and a lambda that captures a borrow.

A statement names the variable when the name is in its code, also in a nested block, a lambda or an interpolation (`'%{r}'`). A name in a comment, in the literal part of a string or after a `.` (`h.r` is a member) does not count. The declarations of the top level (functions, types, `const`, `global`, `use`) are not statements of the block for this.

A local that another live local points into keeps its borrows for as long as that other local lives, even after its own last statement. This is the case for a borrow of the local (`hr := &h`) and for a value that holds a borrow of a place in it (`g := H{b: &w.x}` keeps `w`). Other locals of the block still end after their last statement. After `&&h` is passed to a function, `h` can hold a borrow of a place in any local, so every local of the block stays while `h` lives.

A local given a value out of its own borrow keeps borrowing what it did (`r = idi(r)` for `fn idi(scope e &int) -> scope &int`, `s = s[0..1]`, `r = r`), so the owner still cannot change while the local lives:
```cy
xs := []int{1, 2}
var s [&]int = xs.span()
s = s[0..1]
xs = {}
--> error: This needs exclusive access to `xs`, but another borrow of it is alive.
print(s[0])
```

A local declared before a loop can get a borrow of another owner in the loop only when the loop names the local nowhere else. The borrow checker goes through a loop body only once, with the borrows that the locals hold when the loop begins. The next iteration would begin with the new borrow, and a statement before the assignment could copy it (`q = t`) or read it after the owner changed:
```cy
s1 := []str{'a'}
s2 := []str{'b'}
var t &str = &s1[0]
var q &str = &s1[0]
for 0..2 |i|:
    q = t
    t = &s2[0]
    --> error: `t` gets a borrow of `s2` in this loop that it did not hold when the loop began, ...
```
The whole message is '`t` gets a borrow of `s2` in this loop that it did not hold when the loop began, and the loop uses `t` again. The next iteration would use that borrow before the checker sees it. Declare `t` in the loop, or keep an index or a reference (`^T`) instead.'

For the same reason, the loop cannot name the new owner outside the assignment. An earlier statement of the next iteration could change the owner while the local borrows it (`if i == 1: s2 = {...}`, then `if i == 0: t = &s2[0]`). That error is '`t` gets a borrow of `s2` in this loop that it did not hold when the loop began, and the loop names `s2` elsewhere. The next iteration could change `s2` before the checker sees the borrow. Declare `t` in the loop, or keep an index or a reference (`^T`) instead.'

A read of the owner counts as well (`for 0..xs.len() |i|: if xs[i].len() > 3: best = &xs[i]`), because the check cannot tell it from a change such as `xs[0] << v`. Iterate the list instead (`for xs |&x|: if x.len() > 3: best = x`), or keep the index.

The loop can name the owner when the loop itself borrows it (the list of `for ys |&y|:`). The same holds for a `scope` or `&self` owner that the loop's list borrows (`for self.items |&it|`), and for the capture of a loop around it. A name in a comment, in the literal part of a string or as a field of a literal (`P{hit: 1}`) never counts, neither for the local nor for the owner.

Whether a borrow in a loop is a new one is decided like this:
* A borrow stored in a field (`h.b = &s2[0]`) counts for the local that has the field.
* A borrow of another field of the owner is a new borrow (`&p.b[0]` after `&p.a[0]`).
* A local that held no borrow when the loop began (`var prev ?&str = none`) gets a new one too. A `for` loop can still carry it, as described below.
* A borrow of an owner that the local already held is not a new borrow (`for xs |&x|: if x.len() > best.len(): best = x`).

A local that the loop assigns but names nowhere else is read after the loop with both borrows (`for ys |&y|: if y.len() > 1: found = y`).

A `for` loop can carry a borrow to its next iteration when the new owner is the list that it iterates. The loop borrows the list until it ends, so nothing in the loop changes it. This works under these conditions:
* The loop names no other local declared before it that can hold a borrow. A statement before the assignment could copy the borrow to such a local.
* Nothing points into the local that carries the borrow.
* In a function with a `scope` parameter, the list is that parameter.

```cy
fn pairs(xs []str):
    var prev ?&str = none
    for xs |&x|:
        if prev |p|:
            print('%{p.*} -> %{x.*}')
        prev = x
```
Outside these conditions the rules above apply, so a loop that names the local again is an error. That includes a loop with another such local or parameter (`keep = prev`, `set(&&w, prev)`), a borrow stored in a field (`h.r = x`), and a borrow that an outer loop carries, since the list of an inner loop is borrowed only while the inner loop runs.

A `while` loop over the indexes does not borrow the list. Compare `xs[i-1]` and `xs[i]` there. A loop over the indexes whose head names the list does not borrow it either (`for 0..ys.len() |i|: ... hit = &ys[i]`). It names the owner outside the assignment, so it is the second error above unless a `break` follows the assignment.

A `break` right after the assignment, on the next line of code in the same block, leaves the loop before its next iteration (`hit = &xs[i]`, then `break`). The rules above then do not apply to that loop, but they still apply to a loop around it.

A local that holds a borrow can be borrowed again for one statement. The new borrow cannot be kept in another local when it conflicts with the one that the first local holds:
```cy
type Foo:
    xs []int

f := Foo{xs: {1, 2, 3}}
r := &&f
r.xs.append(4)      -- Reborrows `f` through `r` for this statement.
print(r.xs.len())   --> 4
s := &r.xs[0]
--> error: Cannot borrow `f` while an exclusive borrow of it is alive.
```

A member access, a field assignment and a method call dereference as many times as they need. When `hr` is a borrow of a reference (`&^H`) or a borrow of a borrow, `hr.n`, `hr.n = 1` and `hr.get()` are `hr.*.n`, `hr.*.n = 1` and `hr.*.get()`:
```cy
type H:
    n int

fn (&H) get() -> int:
    return self.n

fn read(b &^H) -> int:
    return b.n + b.get()

h := ^H{n: 5}
print(read(&h))   --> 10
```
An index (`xs[0]`), `.?` and `.!` take only one `.*` on their own. For `lr &^[]int`, write `lr.*[0]`.

Some dynamic data structures let you borrow an inner element:
```cy
a := Array[int]{1, 2, 3}
elem := &a[2]
elem.* = 300

print(a)
--> {1, 2, 300}
```
The element that `elem` points to can be mutated because its address stays the same while `elem` is alive: the array cannot be resized until then.

### Exclusive borrows.
Like a borrow, an exclusive borrow grants **mutability** to a value.
Only a **single** exclusive borrow can be alive, and only as long as no other borrows are alive.
Exclusivity can be a useful constraint when an indirect buffer or value is invalidated.
Since no other borrows can be alive at the same time, no borrows can become invalidated. Exclusivity also enables no-alias optimizations.

> _Background._ The line between `&T` and `&&T` is not reading against writing. It is whether a change can invalidate another borrow. A shared borrow can write a number or another unmanaged value in place, which lets a loop count in a struct that it is reading. Replacing a managed value or growing a buffer can move memory, and needs `&&T`. Rust ties every write to exclusivity. The cost of the looser rule is that `&T` does not promise that a callee leaves the value unchanged.

The `&&` prefix operator exclusively borrows a value.
An exclusive borrow type is written `&&T`, where `T` is the type that the borrow points to.

`Array` is a type that requires an exclusive borrow for operations that can resize or reallocate its dynamic buffer:
```cy
a := Array[int]{1, 2, 3}
invalidate(&&a)

fn invalidate(arr &&Array[int]):
    a << 4
    if arr.len() > 3:
        arr.clear()
```
The append `<<` and `clear` methods automatically obtain an exclusive borrow of `self`, without an explicit `&&` operator.

Resize operations such as `<<` and `clear` require an exclusive borrow because they can reallocate a dynamic buffer, which would invalidate other borrows.

It is a compile error to obtain an exclusive borrow while another borrow is alive. A borrow stored in a local ends after the last statement that names it, so the owner can be resized after that:
```cy
a := Array[int]{1, 2, 3}
elem := &a[2]
elem.* = 300
a << 4
-- Ok. `elem` is not used after `elem.* = 300`.

elem2 := &a[2]
a << 5
--> error: This needs exclusive access to `a`, but another borrow of it is alive.
print(elem2.*)

append_to(&a[2], &&a)
--> error: Cannot pass an exclusive borrow of `a` together with another argument that borrows `a`.

fn append_to(elem &int, arr &&Array[int]):
    arr << elem.*
```
The same holds for a template function and a generic method (`fn f(%T type, r &T, b &&Array[T])`).

A `^T` in a local that is given as a `&T` is a borrow of the local, like `&r.*`. The local cannot get another reference while the borrow is alive:
```cy
fn show(o &Foo, r &&^Foo):
    r.* = ^Foo{}

r := ^Foo{}
show(r, &&r)
--> error: Cannot pass an exclusive borrow of `r` together with another argument that borrows `r`.

var o &Foo = r
r = ^Foo{}
--> error: This needs exclusive access to `r`, but another borrow of it is alive.
print(o)
```

A borrow stored in a local ends after the last statement that names the local, as described above. A function, type, `const` or `global` that is declared later in the block does not count as such a statement. This is so even when its body names a local of the same name, because it cannot read the block's locals.

An element of a span borrows what the span borrows, so it keeps the owner borrowed even after the span's last use:
```cy
xs := {'a', 'b'}
sp := xs.span()
r := &sp[0]           -- also `r := &xs.span()[0]`
xs = {'zz'}
--> error: This needs exclusive access to `xs`, but another borrow of it is alive.
print(r.*)
```

While a later argument of a call runs, the receiver and the earlier arguments of that call are still borrowed. So a call inside the later argument cannot exclusively borrow the same place, and neither can a `&&self` method that is called on the place. The outer call would read the place after it changed:
```cy
type V:
    n int

fn (&V) add(k int) -> int:
    return self.n + k

fn reset(v &&V) -> int:
    v.n = 5
    return 3

v := V{n: 1}
v.add(reset(&&v))
--> error: Cannot borrow `v` exclusively while the receiver `v` is still borrowed in this expression, because that borrow would see the change. Assign the inner call to a local first.

k := reset(&&v)
v.add(k)          -- 8
```
The same goes for these borrows:
* an explicit argument (`sum(&v, v.bump())`)
* an operator method (`s + put(&&s)` with a `str` local)
* the left side of `==`
* a borrow field of a literal
* `self` inside a method (`self.v.add(self.zap())`)

A closure that is passed as an argument counts as such an inner call.

Reading the place in the inner call is fine (`v.add(read(&v))`). Borrowing another field exclusively is fine as well (`plus(&v.n, set(&&v.m))`), but fields are told apart at the first level only.

Some receivers see the change instead, so the inner call is allowed there:
* The receiver of a call that changes it, since the call does not read the old value: `xs.append(xs.pop().?)` and `xs += xs.pop().?`.
* The receiver of an index assignment (`xs[0] = grow(&&xs)`) and a receiver that is an element of a list or a map (`m['a'].append(rm(&&m))`), since their place is found after the arguments.

While an exclusive borrow is stored in a local, no other borrow of the owner can be made, including the implicit `&self` borrow of a method call:
```cy
a := Array[int]{1, 2, 3}
ex := &&a
r := &a
--> error: Cannot borrow `a` while an exclusive borrow of it is alive.
print(a.len())
--> error: Cannot borrow `a` while an exclusive borrow of it is alive.
ex << 4
```

An exclusive borrow that a local, a parameter or a field already holds is checked again where it is passed on as `&&T`. It cannot be passed on while another local borrows through it. A loop counts as well, because it borrows what it iterates until it ends:
```cy
type Foo:
    xs []int

fn (&&Foo) grow():
    self.xs.append(0)

fn (&&Foo) each():
    for self.xs |x|:
        print(self.xs.len() + x)    -- Ok. A read.
        self.grow()
        --> error: This needs exclusive access to `self`, but another borrow of it is alive.

fn first(r &&Foo):
    s := &r.xs[0]
    r.grow()
    --> error: This needs exclusive access to `r`, but another borrow of it is alive.
    print(s.*)
```
Copies of one exclusive borrow (`r2 := r`) point to the same value and do not conflict with each other.

A borrow that is assigned to `_` ends with its statement (`_ = r.add(1)`).

A borrow into one field does not conflict with an exclusive use of another field: inside `for self.xs |x|:` the body can call `self.names.append(x)`.

An assignment first evaluates the indexes and keys of its place, then the right side, and only then finds the place. For example, `xs[i()].n = f()` calls `i`, then `f`, and stores into the `xs` that `f` leaves. So a right side that replaces the object or the list on the left is safe, and the value goes to the new one:
```cy
type Conf:
    n int

global C ^Conf = ^Conf{n: 1}

fn reload() -> int:
    C = ^Conf{n: 100}
    return 7

C.n = reload()
print(C.n)  -- 7, in the new object
```
`x op= y` stores the result the same way. When the left side is a number, it is read before `y` runs. A `str` or a list is read by `+` itself, after `y`.

An assignment to a place of a managed type evaluates the place once and writes the new value before it deinitializes the old one. So a call in the place runs once (`v[next()] = x`, `v[next()].name = s`, `pick().* = x`). When the old value's `@deinit` suspends and is cancelled, the new value stays in the place.

The same holds for a global (`G = v`) and for a member that was moved out and is assigned again. The old value's `@deinit` sees the new value in the global. When that `@deinit` writes to the global, its write is the one that stays.

An assignment that destructs the old value needs exclusive access too. This is the case when the type of the local, the field or the element is managed (an array, a `str`, a struct that has such a field). The assignment conflicts with a borrow that points into a buffer of the old value, and with a loop over such a buffer.

A borrow of the place itself (`&x`, `&g.xs`) stays valid and reads the new value, and so does a borrow of a value that is not managed. The first assignment below conflicts, the other two do not:
```cy
g := Foo{xs: {1, 2, 3}}
s := &g.xs[0]
g.xs = {7}
--> error: This needs exclusive access to `g`, but another borrow of it is alive.
print(s.*)

x := 1
c := &x
x = 7
print(c.*)
--> 7

t := 'abc'
p := &t
t = 'zzz'
print(p.*)
--> zzz
```

A value that contains an exclusive borrow (a struct with an `&&T` field, `?&&T`) keeps exclusive access to the owner like the borrow itself. It is checked the same way when it is passed to a function. It borrows from every local that one of its fields borrows, including through a borrow that is assigned to a field later:
```cy
type Holder:
    r &&Foo

f := Foo{xs: {1, 2, 3}}
h := Holder{r: &&f}
print(f.xs.len())
--> error: Cannot borrow `f` while an exclusive borrow of it is alive.
h.r.grow()
```
A call cannot get such a value together with a borrow of the same place either. `show(&f, Holder{r: &&f})` is an error like `show(&f, &&f)`. Borrows of different fields are allowed (`emit(Out{p: &&d.buf}, &d.name)`). One value cannot hold both borrows: 'Cannot keep an exclusive borrow and another borrow of the same place in one value.' It cannot hold two borrows of one variable either when the compiler cannot tell their places apart: `P{a: &xs[0], b: &&xs[i]}`, a borrow that an `if` expression selects, or the result of a `scope` call. Different fields and different constant indexes are allowed.

A shared borrow gives no exclusive access to what is behind it. An exclusive borrow that is read through a shared borrow (`b.*` of `b := &r`, `self.r` in a `&Holder` method) cannot be passed on as `&&T`: 'Cannot use an exclusive borrow that is read through a shared borrow.'

A shared borrow does not replace or change a managed value behind it either, because another shared borrow of the same owner can point into that value:
```cy
type Foo:
    xs []int
    n  int

fn (&Foo) grow():
    self.xs.append(1)
--> error: Cannot borrow exclusively through a shared borrow. Declare the borrow as `&&T`.

fn (&Foo) reset():
    self.xs = {}
--> error: Cannot replace a managed value through a shared borrow. Declare the borrow as `&&T`.

fn (&Foo) count():
    self.n += 1       -- A value that is not managed is written in place.
```
Declare the receiver or the parameter as `&&T` instead (`fn (&&Foo) grow()`, `fn fill(out &&[]int)`). The call then needs exclusive access: `s := &f.xs[0]` followed by `f.grow()` and a later use of `s` is the error 'This needs exclusive access to `f`, but another borrow of it is alive.'

The rule for shared borrows also holds for an element (`self.items[i].name = 'x'`) and for a dereference (`p.* = {}` of `p &[]int`). It does not hold behind a reference or a pointer (`self.node.xs.append(1)` of `node ^Node`). It does not hold in `@deinit` either, which has the only access to the value that it ends.

The rule also holds for the borrow that a `scope` call returns, which is reached the way its `scope` argument is. `pick(h).xs = {}` of `fn pick(scope h &H) -> scope &H` and `h &H` is an error. So is a `scope` argument that holds a shared borrow, as a literal (`pw(W{p: h}).xs = {}` of `type W: p &H`), as an option (`?&H`), in a variable (`w := W{p: h}`) or as the result of a call (`pw(mk(h))`), because the returned borrow can be the one it holds. When the argument borrows a value of such a type (`peek(&&p)`, `peek(&p)` or a `q &&P` passed on, of `fn peek(scope p &&P) -> scope &Tok` where `P` has a `&T` field), the result can be that borrow or point into the value, so it is an error too. An index of a list, vector or map (`ws[1].tag = {}`) is a place in it and is not affected. Return `&&Tok` instead: an exclusive borrow cannot come from the shared one.

A borrow cannot be an element of a type that keeps its elements in a buffer (`[]&int`, `Array[Holder]`, a `Map` of borrows), because its lifetime is not checked there. Use an owned type, `^T` or a vector `[N]T`.

A managed value cannot be moved while a local borrows from it:
```cy
h := move g
--> error: Cannot move `g` while a borrow of it is alive.
```

### `self` borrow.
A method can be declared to accept a borrow or an exclusive borrow of the `self` receiver:
```cy
type Foo:
    a int

fn (&Foo) mutate():
    self.a = 123
```

A `&Foo` receiver writes the fields that are not managed (`int`, `float`, `bool`, a struct of those). To replace or change a managed field (`str`, `[]T`, `Map`, a struct with one), declare the receiver as `&&Foo`. [Choosing a receiver](#choosing-a-receiver) lists what each receiver can do, with the error messages.

A method call automatically attempts to obtain the borrow type that the method specifies:
```cy
f := Foo{a: 1}
f.mutate()
-- Obtain borrow to `f`.
```

### `scope` parameter.
A function can only return a borrow if the scope of the borrow is bound to a parameter that is a borrow, or that holds a borrow or a reference. The `scope` modifier makes this possible:
```cy
fn (scope &FooArray) @index_addr(idx int) -> scope &Foo:
    return &self.inner[idx]
```
The `scope` binding informs the callsite that the returned borrow belongs to the same scope as a borrowed argument. This ensures that the lifetime of the returned borrow does not exceed the lifetime of the borrowed argument.

The returned value cannot point into a local of the function. It cannot point into a `scope` parameter that is passed by value either (`return &w.x`, `return &xs[0]` of `scope xs []T`), because the copy ends with the call. Both hold whether the value points there directly or through a local, a literal or a loop. Instead of a parameter that is passed by value, take a borrow (`scope xs &[]T`, called with `first(&xs)`). A borrow or a span that a by-value parameter holds (`w.p`, `&w.span[0]`) can be returned.

Every branch of the returned value (`if`, `switch`, `?else`, `!else`) must borrow from a `scope` parameter, whatever the order of the branches. The same check applies to `?&T`, `!&T` and borrow containers. For example, `return if (k == 1) &p[0] else &y` is the compile error 'The returned borrow must point to what the `scope` parameter `p` borrows.'

Some calls do not mark the place that the result borrows while the rest of the expression is computed. These are the calls of a `scope` function that takes a reference by value (`scope h ^H`, `scope t ^Dyn[T]`) or a borrow of one (`scope hr &^H`), and `xs.span()` of a list. An index or argument that runs script code after such a call could change the place. So it is a compile error, even when that code changes something else. Compute the index or argument in a statement before. A method (`h.items()[f()]`) marks its receiver, so it is not affected:
```cy
print(items(h)[f()])   -- Error: 'A value borrows `h` behind a reference, but a later index or argument could change ...'
i := f()
print(items(h)[i])
```

A returned borrow can point behind one reference only. This is the reference that the `scope` parameter is (`scope h ^H`) or points to (`scope hr &^H`), or a reference that the method gets as its receiver (`h.first()` of `h ^H`). While a local of the caller keeps the result, the caller checks the target of that reference like any [borrowed place behind a reference](#changing-a-borrowed-place-through-another-name). A place behind another reference is not checked, so returning a borrow of it is a compile error:
```cy
type H:
    xs []int

type W:
    h ^H

fn first(scope hr &^H) -> scope &int:
    return &hr.xs[0]      -- Behind the target of `hr`.

fn first_of(scope w &W) -> scope &int:
    return &w.h.xs[0]
    --> error: Cannot return a borrow of a place behind `w.h`. ...
```
Return the reference (`^H`) instead, and borrow from it at the caller.

The rule follows the borrow through the locals of the function, the way the borrow checker follows its owner. The same compile error is reported for:
* a struct local that holds the borrow (`b := B{p: &hr.next.?.xs[0]}`, then `return b.p`)
* an optional local (`o := hr.next.?.opt()`, then `return o.?` or `return o ?else &hr.xs[0]`)
* the capture of a loop or an unwrap over such a place (`for hr.next.?.xs |&x|: return x`, `while o |y|`, `case .one |p|`)
* a branch of an `if` or `switch` expression
* a borrow of such a local (`pp := &q`, then `return pp.*`)
* an option conversion (`?&str(q)`)
* a vector element (`[2]&str{q, &hr.xs[0]}[0]`)
* a multiple assignment (`y, k := q, 1`)
* copies of those locals

Such a local can be returned after it is given a borrow behind the `scope` parameter again in the same block (`q = &hr.xs[0]`). When the assignment is in a branch (`if c: q = p`), the local still holds the other borrow where the branches join.

A local declared before a loop cannot first get a borrow behind another reference in the loop (`for hr.next.?.xs |&x|: p = x`), because a copy that an earlier statement makes in the next iteration (`q = p`) would hold it. That is the compile error '`p` would carry a borrow of a place behind a reference other than the `scope` parameter into the next iteration of this loop, where a `scope` function cannot follow it. Declare `p` in the loop, or keep a reference (`^T`) instead.'

The caller checks the target of the reference in these cases as well:
* The reference is lent through a borrow (`p := &h`, then `first(p)`, or a parameter `hr &^H`).
* The reference is an element (`first(&hs[0])`, `first(&m['a'])`).
* The call is a branch of an `if` expression or of `?else`.

An element follows the rule for [kept paths](#changing-a-borrowed-place-through-another-name): `take(first(&hs[0]), h2)` is checked while `take` runs, and `r := first(&hs[0])` is a compile error.

A reference that a call returns (`first(href(&w))`) cannot be read again to check its target. So the result cannot be kept by a local, or by a call that can change the target: 'A `scope` call borrows the target of the reference `href(&w)`, which is read with a call, and the returned borrow is kept after the call. Keep the reference in a local first (`n := ...`), then pass it.'

When a method of a trait object returns a borrow (`d.fst()` of `d ^Dyn[Fst]`), the result borrows the object behind the reference. The type and size of that object are not known, so it cannot be checked. You can use the result in the same expression (`print(d.fst().*)`), but it cannot be kept by a local, or by a call that can change the object: 'A method of the trait object `d` returns a borrow. The borrow cannot be kept by a local, or by a call that can change the object, because the object behind the reference cannot be checked while the borrow lives. Read the value in the same expression (`print(d.fst().*)`), or call the method on the concrete type.' The same holds for an element of a span that such a method returns (`r := &d.items()[0]`) and for the result converted to an option (`?&str(d.fst())`).

A loop over such a span (`for d.items() |x|:`, `for ds[i].items()[1..] |x|:`) is checked while it runs, like a loop over the span of a concrete type. A change of the object in the body through another reference is the panic 'Cannot change `h.xs` while a call or a loop up the stack borrows `d`, which shares its memory, ...'. The loop holds the object, so the body can give `d` a new one.

Every method called on a `^Dyn[T]` marks the object like this while it runs. When the method returns a borrow, the mark stays to the end of the statement (`d.items()[change(h)]`). An argument that changes the object (`d.put(grow(h))`) runs before the object is marked.

A `scope` function cannot return a borrow of the object of a `^Dyn[T]` field or local (`return self.d.items()`), as with a `^T`. The borrow that a `scope` function returns for a `^Dyn[T]` argument (`go(d)`) cannot be kept either: 'A `scope` call borrows the object of `d`, which it takes as a trait object. ...'.

On a concrete type, the element (`r := &h.items()[0]`) or the option keeps `h` borrowed like the result itself. So do these borrows:
* a place read through the result (`r := &h.fst().*`, `r := &h.efst().name`)
* a `scope` call on an element of the span (`s := h.elems()[0].tags.span()`)
* any of these borrows when it is given by a branch of an `if` or `switch` expression or of `?else` (`r := if (c) &h.items()[0] else &h.items()[1]`)

Only a named function returns a borrow. A lambda and a function type cannot return a borrow or a borrow container (`&T`, `?&T`, `!&T`, a struct with a borrow member). The reason is that a lambda has no `scope` parameter, and that a call of a function value does not tie its result to an argument.

For a lambda, `fn(n int) -> &int: return &n` is the compile error 'A lambda cannot return a borrow (`&int`). Declare a named function with a `scope` parameter and a `scope` return type.' A lambda whose inferred return type is a borrow (`fn(n int) => &n`) is the same error. For a function type, `fn(&int) -> &int` is the compile error 'A function type cannot return a borrow. Only a named function with a `scope` parameter and a `scope` return type can.'

A function that returns a borrow can be a value (`g := first`), but it cannot be called through the value (`g(&xs)`, `fs[0](&xs)`, or in a generic function that got it). That call is the compile error 'A call of a function value cannot return a borrow, because the result is not tied to an argument. Call the function by its name.' An alias `use g = first` is a name, so a call through it is fine.

Any type that contains a borrow member becomes a borrow container and requires the `scope` binding:
```cy
type FooIterator:
    rec &FooArray
    idx int

fn (scope &FooArray) iterator() -> scope FooIterator:
    return {
        rec: self,
        idx: 0,
    }
```

A borrow container value lives only as long as the shortest lived local that it borrows. Assigning it to a local of an outer block is a compile error:
```cy
type Ref:
    p &int

z := 1
var r Ref = Ref{p: &z}
begin:
    y := 2
    r = Ref{p: &y}
--> error: `r` cannot outlive `y`.
```

The same holds in these cases:
* The value is wrapped in an option (`var o ?Ref`).
* The value comes from an `if` or `switch` expression or a `?else` or `!else` default.
* The value is assigned to a field or an element (`o.r = Ref{p: &y}`).

A function cannot store a borrow of one of its own locals, or of another parameter, behind a parameter: `self.r = Ref{p: &y}` is the compile error 'The value behind `self` cannot outlive `y`.' Only a `scope` parameter can be stored there (`fn (&&Outer) set(scope p &int): self.v = View{a: p}`). The caller then checks every other borrow argument as if the `scope` argument were assigned to a field of it: `o.set(&z)` is the compile error '`o` cannot outlive `z`.' when `z` ends first. The stored borrow can point into what the `scope` argument borrows (`dst.p = &xs[0].ns[0]` of `scope xs &[]It`), so while `o` is in use, a change of an element of a list in the argument through a copy of the list panics, as for the result of a `scope` call.

A borrow that can come from one of several branches (`if (c) &y else &a[0]`) borrows from the owner of each branch, so `a` cannot be modified while the borrow is in use. This holds even when the borrow is stored in a field or an element, or passed as an argument: `f(if (c) &y else &a[0], &&a)` is a compile error.

A case capture of a `switch` borrows what the control borrows. A value capture `|p|` of a borrow payload borrows the value that the control borrows from. A borrow capture `|&v|` borrows the local that holds the control. A borrow of a case local cannot leave the case: `case .one |n| => &n` is the compile error 'The result of `switch` cannot outlive `n`.'

An option or a choice that holds borrows and no managed value (`?&int`, `?P` of `type P: a &int`, `case r &int`)
counts as the borrows that it holds, so an assignment to it is not checked against a borrow of its own payload. Such
a borrow is an error: `p := &w.?` of `w ?&int` is 'Cannot borrow `w.?` in place: it is in the payload of an option or
a choice that holds borrows and no managed value, and an assignment to that option or choice is not checked against a
borrow of its payload. Copy it instead.'. So is a place further inside the payload (`&w.?.a`, an element of a vector
in it), a span of a vector in it (`w.?[..]`) and a `scope &self` method of the payload (`w.?.slot()`, also
`w?.slot()`, a generic method and a user `@index_addr`). `case .r |&x|` is 'Cannot capture the payload of `b` by borrow: ... Capture it by value: `|x|`.'. Copy
the payload: `p := w.?` is the borrow itself. A `&self` method that returns no borrow (`w.?.get()`) and an element
read (`w.?[0]`) are fine, and so is a `&&self` method that is not `scope` (`b.!n.bump()`). A place of plain data in
the payload (`case num int`) can still be borrowed shared, but not exclusively: `p := &&b.!n` then `b = B.r(&m)` would
write over the borrow of the other case.

A borrow of a place in a borrow container (`&&r`, `&r.p`) points into the container. So it cannot outlive the container either, even when the local that the container borrows from lives longer.

A copy of a borrow that is read out of a container (`p = r.p`, `p = xs[i]`, `p = r.inner.p`, an option field `r.o`) borrows what the container borrows instead. It can outlive the container, but not the locals that the container borrows, and it keeps all of them borrowed.

There is an exception: when the container can hold a borrow of a place in another borrow container (`H{b: &w.x}`, `h.b = &w.x`, or after `&&h` was taken), the copy cannot outlive the container. The same holds for a borrow of a place that is read through a borrow of the container (`&hr.b` of `hr := &h`), and for a copy of a container that holds a borrow of a place in another container (`r = h` of `h := H{b: &w.x}`).

An unwrap capture of `if` and `while` (`if o |q|:`) borrows what the option borrows, like a `switch` capture: `r = q` compiles when `r` does not outlive that owner. A borrow of a capture of a value (`r = &q`) cannot leave the branch.

A choice with a borrow payload (`case some &int`) is a borrow container like a struct with a borrow member. It is returned through a `scope` return type, and it cannot be lifted with `^`.

A vector of borrows (`[2]&int`) is a borrow container. Its elements can borrow several locals. The vector keeps all of them borrowed, and it lives only as long as the shortest lived one. It can be iterated, including through a span (`for xs[1..] |p|:`), and a capture borrows what the vector borrows.

A copy of a borrow container (`r = h`) keeps all the owners of `h` borrowed, and it cannot outlive any of them. This includes the owner of a borrow that was stored in `h` after `h` was declared (`h.b = &z`). A borrow stored through a borrow (`pp.* = &z`) is checked like one stored in a field.

### `sink` parameter.
The `sink` modifier declares that a function takes ownership of an argument. It transfers ownership as [`move`](#moving) does, but another side decides: with `move x` the caller gives the value away in one call, and with `sink` the function takes it in every call, so the caller does not write `move`:
```cy
fn total(xs []int) -> int:
    return xs.len()

fn eats(sink xs []int) -> int:
    return xs.len()

a := []int{1, 2, 3}
print(total(a))         -- `a` is copied and can still be used.
print(total(move a))    -- The caller gives `a` away.

b := []int{1, 2, 3}
print(eats(b))          -- `b` is moved without `move`.
```
Use `sink` for a function that ends or converts its argument, such as a method that takes the buffer out of its receiver. A function that only stores its argument, such as `append`, does not need it: take a plain parameter and let the caller write `move`. To keep a value that is passed to a `sink` parameter, copy it first (`c := b`, then `eats(c)`).

A `str`, a `^T` or another parameter that the caller lends ([Passing arguments](#passing-arguments)) is not owned by the function, even when the caller writes `move`. With `sink` the function owns it.

This method gives the buffer of an array away:
```cy
fn (sink Array[]) as_buffer() -> Buffer[T]:
    buf := self.buf
    length := self.length
    cap := self.cap()
    meta.consume(self)    -- `self` ends here without its `@deinit`.
    return {
        base: buf,
        length: length,
        header: cap,
    }
```
The function owns `self`, so `self` would be deinitialized when the function returns. The `@deinit` of `Array` frees the buffer, and the returned `Buffer` would point to freed memory. `meta.consume(x)` ends the local `x` without calling the `@deinit` of its type. The members of `x` are still deinitialized; those of `Array` are a raw pointer and numbers, so nothing runs here. The local is checked as if it was [moved](#moving): it cannot be used after that, and it cannot be consumed while a borrow of it is alive.

`consume` is not implied by `sink`, because most functions that own an argument should deinitialize it:
```cy
use meta

type Res:
    id   int
    name str

fn (&&Res) @deinit():
    print('deinit %{self.id}')

fn (sink Res) finish() -> int:
    return self.id        -- `self` is deinitialized here.

fn (sink Res) release() -> str:
    name := self.name
    meta.consume(self)    -- `@deinit` is not called. `self.name` is released.
    return name

a := Res{id: 1, name: 'one'}
print(a.finish())         --> deinit 1
                          --> 1
b := Res{id: 2, name: 'two'}
print(b.release())        --> two
```
Call `consume` only when the function has taken over what the `@deinit` would release, such as a raw pointer or a handle: nothing else releases it. A member that owns memory needs no care. `name := self.name` keeps a copy of the `str`, and `consume` releases the one in `self`. A list has a `@deinit` too: `consume` of a local `[]T` itself leaks its buffer and elements, while a list member is released. A value of a type without a `@deinit` is deinitialized as usual.

A local passed to a `sink` parameter is moved into it, so the local cannot be used after the call. This holds for a template parameter too (`sink x %T`). The move is checked as a [`move`](#moving): a loop cannot pass a local declared outside it, and a local cannot be passed while a borrow of it is alive ('Cannot move `a` while a borrow of it is alive.'). A member, an element or a value behind a pointer (`b.name`, `xs[0]`, `p.name`) is copied, and the place keeps its value. To give the member away instead, write `move b.name`. A `NoCopy` member of a local moves without `move`; behind a pointer it cannot be copied: 'Cannot copy `Foo`: the type implements `NoCopy`.'

### Deinitializers.
When a value is no longer alive, its deinitializer is invoked.
Under normal conditions, the procedure follows these steps:
1. The value's custom `@deinit` method is invoked.
2. The deinitialize procedure is performed for any child values (defined as type members).

Custom deinitializers can be declared with a `@deinit` method:
```cy
type File:
    fd int

fn (&File) @deinit():
    C.close(self.fd)
```

At the end of the program, the locals of the main block are deinitialized first (in reverse declaration order), then the globals. A local's `@deinit` can still read the globals:
```cy
global log Log = Log{}

type Res:
    name str
fn (&Res) @deinit():
    log.write('deinit %{self.name}')   -- `log` is still alive.

r := Res{name: 'r'}
-- End of program: `r.@deinit()`, then `log.@deinit()`.
```
Locals of a function are deinitialized when the function returns, before the program ends.

The globals of a module are deinitialized in the reverse order of their declarations, and a module is deinitialized before the modules that it uses. So a `@deinit` can use the globals that are declared before the one that holds the value:
```cy
global closed []str = {}
global conn Conn = Conn{name: 'db'}

type Conn:
    name str
fn (&Conn) @deinit():
    closed << self.name     -- `closed` is still alive.
```
If `closed` is declared after `conn`, it is gone by then, and the `@deinit` panics: 'Cannot use the global `closed`, which is already deinitialized. ... Declare `closed` before the global whose `@deinit` uses it.'

The check is for globals that hold heap values (`str`, `[]T`, `^T`, a struct with one). An `int` global can be used to the end.

On thread panic, no `@deinit` is invoked. The runtime sweeps the heap objects and raw buffers that are still alive (memory only). A `@deinit` of your own that releases something outside of the program does not run. The handles of `os.File` and of the sockets of `net` are closed all the same, also when the thread that panics is a spawned one: the other side of its connections reads the end of the stream.
Embedders that enable `single_run` in `CLEvalConfig` get the same sweep instead of the main block's deinitializers. So a script that relies on `@deinit` for cleanup needs the default `single_run = false`.

## Shared references.
Shared references `^T` point to objects (values that were allocated on the heap).
The usage of shared references has been described in [Basic types -> References](#references). This section describes their implementation details and how the runtime manages them.

### ARC.
Objects in Cyber are reference counted. Each shared reference retains the count upon initialization and releases the count when it goes out of scope. The value that the reference points to is deinitialized and freed when the reference count reaches zero. This is also known as ARC (automatic reference counting).

Shared references are meant to describe a shared dependency on an object when single value ownership would be inconvenient. They are not meant to describe a cyclic graph of objects, where there is no clear ownership hierarchy. In fact, a reference cycle is a sign of a bug in the program and is [reported](#cycle-detection).

### Retain optimizations.
Reference counting is not zero-cost. Retaining and releasing an object's reference count is a write operation, so the compiler looks for opportunities to keep the bookkeeping to a minimum.
A significant amount of retain/release ops can be avoided when the lifetime of a reference is known on the stack.
For example, passing a reference to a function call doesn't need a retain, since the reference is guaranteed to be alive when the call returns.

### Default allocator.
A release build of the `cyber` command uses `mimalloc` for the heap. An MSVC build uses libc `malloc` instead, and a WebAssembly build Zig's allocator. The build option `-Dmalloc` selects another one. A VM that a host creates with `cl_vm_init` uses libc `malloc`, and `cl_vm_init_mem` takes the functions of the host.

### Back references.
There is no weak reference type, and none is planned: a reference cycle is a bug, not a structure to support. A back reference from a child to its parent cannot be a `^T` without forming a cycle. Keep an index or a key of the parent instead, or pass the parent to the function that needs it. For example, a doubly linked list keeps its nodes in a slice and links them by index, `prev ?int` and `next ?int`, so no two nodes keep each other alive (`examples/lru_cache.cy`).

### Changing a borrowed place through another name.
The borrow checker counts locals. A place in a global or behind a `^T` has other names too: the global itself, or
another reference to the same object. While a call, a `for` loop or a local borrows such a place, changing it through
another name would free what the borrow points to. So the runtime checks for such a change and panics, like Swift's
exclusivity enforcement:
```cy
type H:
    xs []str

global g ^H = ^H{xs: {'a', 'b'}}

fn reset():
    g.xs = {}

h := g
for h.xs |x|:
    reset()     -- panic: Cannot change `g.xs` while a call or a loop up the stack borrows `h.xs`, ...
    print(x)
```
To check this, the runtime records the borrows of such places:
- A borrow argument is recorded while the call runs. Borrow arguments are `&`, `&&`, a method receiver and the view that
  `print` takes.
- The place of a `for` loop is recorded until the loop ends.
- A list whose elements own memory shares them with its copies, so a loop over a local list and a borrow argument
  into one are recorded too ([Slice operations](#slice-operations)).
- The payload that a `switch` case captures with `|&x|` is recorded until the last statement of the case that names `x`.
  Compute what the change needs first (`n := x[0]`, then `h.c = Ch.n(n)`). A lambda in the case cannot capture such an
  `x`.
- A borrow kept in a local is recorded too, as described further below.

What a record covers depends on the borrow:
- A reference lent as a borrow records its whole target: `h.walk()` with a `&H` receiver, `for l |x|` over `l ^[]str`.
- A borrow of a list or map element records the list or the map (`h.m` for `h.m[k]`), because the list or the map moves
  its elements when it grows.
- A span that a `scope` method returns records its receiver: `take(g.xs.span())` records `g.xs` while `take` runs. So
  does `take(g.xs)`, which lends the list to a `[&]T` parameter, and `one(&g.xs.span()[0])`, which borrows an element
  of the span.

A borrow inside an argument is recorded as well:
- A borrow that a struct literal or an option argument holds: `usew(W{p: &h.*})` for `type W: p &H`, `usew(W{p: h})`, and
  `useo(&h.*)` for `n ?&H`.
- A borrow field read out of a struct literal: `useh(W{p: &h.*}.p)` for `n &H`.
- The borrows of a literal that an argument reaches in one of these ways:
  - Through an element: `useh([1]W{W{p: &h.*}}[0].p)`. An index that is not a constant records every element.
  - Through an option payload: `useh(O{o: &h.*}.o.?)`, `useh((?&H(&h.*)).?)`.
  - Through a method receiver: `W{p: &h.*}.walk()`.
  - Through a borrow that the literal holds: `take(&W{p: &h.*}.p.xs)` and `take(VS{sp: h.xs.span()}.sp[..])`.

The argument of a `scope` parameter also records the references whose target it borrows. `r := first(&h.m.*)` records
`h.m` while `first` runs, so a `first` that assigns `G.m` (the same field) panics. Otherwise the borrow that `first`
returns would point into the old target, which is freed when the statement ends.
- Every reference on the way is recorded: `G` and `G.m` of `first(&G.m.*)`. This includes a call through a function
  value (`f := first`).
- The same holds when the result is not kept (`first(&h.m.*).len()`), for `G` of `first(&G.*)`, and for `h.m` of
  `first(h.m)`.
- An exclusive borrow of the object that holds the reference panics too. A `first` that calls `G.*.touch()` with a `&&H`
  receiver is 'Cannot borrow `G.*` exclusively while a call or a loop up the stack borrows `h.m`, ...'.

Some arguments are compile errors because the call could not record or check their borrows:
- A struct literal is kept for the statement before its field is read in these cases:
  - Its borrow field is read (`W{p: &h.m.*}.p`, `O{o: &h.m.*}.o.?`).
  - It is a borrow receiver (`W{p: &h.m.*}.walk()`).
  - A `&` reaches into it (`&W{p: &G.*}.p.xs`).
  - It owns memory (`V{w: W{p: &h.m.*}, s: 'x'}.w`).

  A borrow in such a literal through a reference that is not a local (`&h.m.*`, `&G.*`) is the compile error '`h.m.*`
  borrows a place behind a reference inside a value of which only a field is passed, so the call cannot check the borrow
  while it runs. Keep the reference in a local first (`n := ...`), then borrow through it.'
- Recording a borrow through such a reference reads the reference before the call. A call that comes before the borrow
  in the same value (`two(W2{k: swap(), p: &h.m.*})`) is therefore the compile error '`h.m.*` borrows a place behind a
  reference, but an earlier call in the same argument could change that reference. Keep the reference in a local first
  (`n := ...`), then borrow through it.'
- The value of an `if` or `switch` expression or of `?else` cannot be recorded when its branches borrow such places.
  This applies to the value itself (`usew(if (c) W{p: &h.*} else W{p: h})`), to a field of it
  (`useh((if (c) W{p: &h.*} else W{p: h}).p)`) and to the value as a borrow receiver
  (`(if (c) W{p: &h.*} else W{p: h}).walk()`). They are the compile error 'An argument borrows `h.*` behind a reference
  through an `if` or `switch` expression, `?else` or `!else`. The call cannot check such a borrow while it runs. Keep
  the value in a local first (`w := ...`), then pass it.' A local records it (see below).

- To record an element of a span, the call reads the reference on the way to it once more. A reference that is read with
  a call, a computed index (`one(&h.es[i - 1].r.xs.span()[0])`), a key that owns memory such as a `str` that is not a
  constant (`one(&g.m[s].xs.span()[0])`), or a key with its own `hash` or `==` cannot be read twice. It is the compile
  error '`g.m[s].xs.span()[0]` borrows a place behind a reference that is read with a call, a computed index or a map
  key, so the borrow cannot be checked while it is used. Keep the reference in a local first (`n := ...`), then borrow
  through it.' With `n := g.m[s]`, `one(&n.xs.span()[0])` works.
- Code of the program that runs after an element of a span was borrowed, but before the call starts, could change the
  place. `two(&g.xs.span()[0], m[K{k: 1}])` with a `hash` in `K` is the compile error 'A value borrows `g.xs` behind a
  reference, but a later index or argument could change the place before the borrow is used. Compute that index or
  argument in a statement before this one.' What the code really changes does not matter. Besides a call of a function,
  the code that counts is listed [below](#code-that-can-change-a-borrowed-place).

A loop over such a branch value records what its branches borrow while the loop runs
(`for (if (c) hh.items() else hh2.items()) |it|:`, including through `[0..]`, `.span()`, `.?` or `[0].tags`). A field of
a struct literal branch (`for (if (c) Wp{s: hh.items()} else ...).s |x|:`) is not recorded, a known limit.

These changes and borrows conflict with a record:
- Assigning a value that owns memory to an overlapping place panics: `g = v`, `h.xs = v`, `h.m[k] = v`, `g.append(v)`.
  The message is 'Cannot change `g.xs` while a call or a loop up the stack borrows `h.xs`, which shares its memory,
  because the borrow would point to freed memory. Change it after that call or loop ends.'
  - Assigning a whole element of a list panics when the fields of the element are borrowed (`G.es[0] = E{...}` while a
    call borrows `G.es[0].tags[0]`). This includes a list behind a reference: `p[0] = E{...}` of `p ^[]E` is checked
    like `p.*[0]`.
  - A record inside a list covers the whole list, so a loop over a global list cannot set its elements either
    (`for G.xs |i, x|: G.xs[i] = x + '!'` panics). Collect the new values and assign the list after the loop, as the
    borrow checker asks of a local list.
- An exclusive borrow (`grow(&&h.xs)`, `h.*.clear()`) cannot overlap a recorded borrow, and a shared borrow cannot
  overlap an exclusive one: 'Cannot borrow `h.xs` exclusively while a call or a loop up the stack borrows `g.xs`, ...'.

The unit is memory, not the object: another field of the same object can change (`p.b = v` in a loop over `p.a`).

A call's record ends when the call returns, so `g.xs = plus(&g.xs)` works. A `return`, a `break` or an error ends it
too. A call that returns a borrow (`hh.items()`) keeps its record until the statement ends. The condition of an `if` or
`while` statement ends before the body, so `while hh.items().len() < 4: h2.xs = h2.xs + {'w'}` works.

Some code is not checked or not recorded:
- A builtin method that runs no code of the program (`h.xs.len()`) is not recorded.
- A method of a builtin generic type is recorded when its type argument is a type of the program with a hook that
  the method can call. A hook is an operator such as `<` or `==`, an `@` function such as `@deinit`, or a method named
  `text` or `hash`. A hook of a field of the type counts too. For example, `G[0].sort()` on a `[][]K` is recorded,
  because it calls the `<` of `K`, which could change `G`. With builtin type arguments (`[]int`, `Map[str, int]`) or a
  type without such hooks, the method is recorded only when it gets a function of the program (`G[0].sort(cmp)`).
- A method that returns a borrow of its receiver (`G[0]`, `M[k]`, `.span()`) is an access and is not recorded.
- `M[k]` and `M.get_or_put(k, v)` are recorded only while the map looks for the entry. A `hash` or `==` of the key that
  changes `M` panics, and the rest of the statement can change `M` (`M[k].xs.append(grow())`). A `hash` that suspends
  its fiber keeps such records of the whole thread alive until that fiber goes on.

A builtin call that suspends a [fiber](#fibers) or resumes one is recorded, because the other fibers of the thread run
while it waits. `G[0].await()` borrows `G[0]` until the future is done, so another fiber that does `G = {}` meanwhile
panics. Copy the future out first (`fut := G[0]`) when the list can change. `time.sleep`, `Future.await`, `Scope.join`,
`Fiber.resume`, `Fiber.cancel` and the waits of `os` (a command, stdin, `Trap.wait`) are such calls.

These rules apply to borrows that a local or a statement keeps:
- A borrow kept in a local (`r := &h.xs[0]`, `w := W{p: &h.xs[0]}`, `f := first(&h.xs)`, `w.p = &h.xs[0]`) is recorded
  until the last use of every local that borrows `h`, or until the block ends. The borrow checker ends the borrow at the
  same last use. A change before that panics:
  ```cy
  h2 := h
  r := &h.xs[0]
  h2.xs = {'zz'}  -- panic: Cannot change `h2.xs` while a local borrows `h.xs[0]`, ...
  print(r.len())
  ```
  The message is 'Cannot change `h2.xs` while a local borrows `h.xs[0]`, which shares its memory, because the borrow
  would point to freed memory. Change it after the last use of that local.' After `print(r.len())`, `h2.xs = {'zz'}`
  works.
  - The temporaries of the statement are released after the record is made, so a temporary whose `@deinit` changes the
    place (`r := &h.xs[idx(^T{id: 1})]`) panics too. In a branch of an `if` or `switch` expression such a temporary is a
    compile error: keep it in a local first.
  - A `return` of a borrow (`return &h.xs[t.n]` of `scope h ^H`) records the place while the function releases its
    locals. A later call in the same `return` that could change the place (`return P{p: &h.xs[0], k: f(h)}`) is a compile
    error.
  - The record lives in the block that takes the borrow, so a local of an outer block cannot keep the borrow.
    `if c: r = &h.xs[1]` with `r` declared before the `if` is the compile error '`r` would keep a borrow of a place
    behind a reference after this block ends, but the place is checked only while the block runs. Declare a new local in
    this block for the borrow, or keep a reference (`^T`) instead of a borrow.'

    The same goes for an option or a struct of the outer block that takes the borrow (`out = r` of `var out ?&str`,
    `w = W{p: r}`, `out = if (c) r else r`). A loop that walks a list of `^Node` keeps the cursor as a reference:
    `var cur ^Node = n`, then `cur = cur.next.?`, not `cur = &cur.next.?.*`. A borrow cursor that walks into the
    elements of a list it reaches (`cur = &cur.kids[0]`, also in one statement) is the compile error '`cur` is set to a
    borrow into the elements of a list that it reaches itself, ...': keep the cursor as a reference or an index. So is
    one that walks behind the references it reaches (`cur = &cur.next.?.*`).
  - The record of a `for` loop ends with the loop. When the loop is over a place behind a reference, a local declared
    before the loop cannot keep the capture or a part of the capture:
    ```cy
    p := ^[]str{'a', 'bbb'}
    var best ?&str = none
    for p.* |&x|:
        if x.len() > 1:
            best = x  -- CompileError
    ```
    The message is '`best` would keep a borrow of a loop capture after the loop ends, but the place behind a reference
    is checked only while the loop runs. Borrow the place before the loop and iterate that (`l := &p.*`, then
    `for l |&x|:`), or keep a copy of the value.' With `l := &p.*` and `for l |&x|:` the record lasts until the last use
    of `best`.

    A lambda cannot capture such an `x` either ('A lambda cannot capture `x`, which borrows a place that a global or a
    reference holds. ...').
  - The path to the place is read again after the statement. So it can have fields, `.*` and `.?`, but not an index or a
    call before the last reference. `r := &hs[0].xs[0]` is the compile error '`hs[0].xs[0]` borrows a place behind a
    reference that is read with a call or an index, and a local keeps the borrow. Keep the reference in a local first
    (`n := ...`), then borrow through it.' With `n := hs[0]`, `r := &n.xs[0]` works.
  - A reference that the path reads from a field (`&h.next.?.xs[0]`) is copied while the borrow is alive, so changing
    the field (`h2.next = none`) does not free what the borrow points to.
  - A borrow of the option's payload itself (`nx := &n.next.?` of `next ?^N`) points at the field, so `h2.next = none`
    panics while `nx` is alive. `&n.next.?` checks the option like `n.next.?`: 'Expected a value with the choice tag
    `1`, found `0`.' when it is `none`. The same goes for a global option (`r := &G.?`, then `G = none`) and an option
    of a function (`&m.cb.?`).
  - The record starts after the statement, so a later call or assignment of the same statement could change the place
    first. `r, k := &h.xs[0], grow(h2)`, `r, h2.xs = &h.xs[0], {}` and `W{p: &h.xs[0], k: grow(h2)}` are the compile error
    '`h.xs[0]` borrows a place behind a reference, but a later call or change in this statement could change the place
    before the local that keeps the borrow is checked. Take the borrow in a statement of its own, or after that call.'
    - A `scope` call that borrows such a place counts like the borrow: `r, k := first(&h), grow(h2)` is the same error.
    - A later expression that runs code of the program without a visible call counts too, such as `str(d)` in
      `p, n := &h.xs[0], str(d)` (see [below](#code-that-can-change-a-borrowed-place)).
    - A call that takes the borrow as an argument (`first(&h.xs)`) records it while it runs, so that is fine.
    - Only one branch of an `if` or `switch` expression or of `?else` runs, so a call in one branch does not come after
      a borrow of another (`r := if (c) &h.xs[0] else first(&h)` works).
  - A `scope` call runs before the arguments after it, so one of them could free the place before the call that takes
    the result gets it. `take(first(&h), grow(h2))` is the compile error 'An argument borrows `h` behind a reference,
    but a later argument of this call could change the place before the call gets the borrow. Compute that argument in a
    statement before this one.'
    - The same goes for the value of an `if` or `switch` expression or of `?else`
      (`take(if (c) &h.xs[0] else first(&h), grow(h2))`), and for a borrow inside a struct argument
      (`takep(P{p: &h.xs[0], k: 1}, grow(h2))`).
    - A branch expression that borrows into the elements of a list is computed before the arguments after it too, so
      a later argument that calls is an error: `gi(if (k == 1) &xs[0].ns[0] else &d, clob())` is '`if (k == 1)
      &xs[0].ns[0] else &d` borrows into the elements of a list from a branch expression, but a later argument of this
      call could change the place before the call gets the borrow. ...'.
    - So does a later field of a literal that holds such a branch expression, also of an outer literal
      (`gvnn(VN{r: if (k == 1) &xs[0].ns[0] else &d, n: clob()})`): '... but later code of the same argument, such as a
      later field of a literal, could change the place before the call gets the borrow. ...'. Any code of the same argument that runs after the branch
      expression counts, except a builtin function that can run no code of the program and changes no list (a copy of
      a `str`, a list literal, `ys.len()`, `name + 'x'`, a string template of plain values). A builtin that can change
      a list (`o: xs.pop()`) counts. The fields of a literal run in the order that the type declares them, not the order they are
      written in, so a field that the type declares before the branch field runs first and is fine.
    - A borrow `&h.xs[0]` as an argument by itself is taken after the other arguments, so it does not have this problem.
    - Any later call that can run code of the program counts, even one that does not change the place
      (`cmp(first(&h), first(&h2))`): keep the first result in a local first.
  - The head of an `if` or a `while` cannot keep such a borrow in a local (`if set(&&w, &h.xs[0]):`), because the record
    would start after the body. Take the borrow in a statement before it.
  - The capture of `if (e) |r|:` or `while (e) |r|:` that borrows such a place (`if (?&str(&h.xs[0])) |r|:`,
    `if (opt_of(&h)) |r|:`) is recorded from the start of the body until the body ends. The borrow checker counts the
    capture the same way.
  - Inside a lambda, a borrow through a reference that the lambda captured (`r := &acc.xs[0]` of a captured `acc ^H`) is
    recorded until the last use of the locals that hold it. A lambda cannot capture a local that holds such a borrow.
- A call that returns a borrow (a `scope` function) keeps its record until the statement ends. Read the value into a
  local first (`v := first(&g.xs).*`) when the rest of the statement changes the place.

To change the value anyway, read what the loop needs into a local first (`xs := h.xs` copies it), or change it after the
loop ends.

#### Code that can change a borrowed place.
Some expressions run code of the program although they do not look like a call of a function. After a borrow in the same
statement they are compile errors as described above, because that code could change the borrowed place:
- A map lookup with a key type that has its own `hash` or `==`: `m[K{k: 1}]`.
- An `@init`, `@index` or `@index_addr` of the program: `C(5)`, `c[0]`.
- `==` of an option, a choice or a struct that holds a type with its own `==`: `a == b` of two `?U`.
- `str(x)` of a type that implements `Display`, and a `Set[K]{...}` whose elements have their own `hash`.
- A copy of a value that has its own `@copy`, or that holds such a value in a field, in the payload of an option, a
  choice or a result, or in an element of a `[N]T`. A copy of a reference or a list does not run `@copy`.

Move the value to a statement before the borrow: `n := m[K{k: 1}]`, then `two(&g.xs.span()[0], n)`.

### Cycle detection.
When shared references form a reference cycle, it is a runtime error. The cycle is found when the program ends. The
locals of the main block and the globals are deinitialized by then, so nothing of the program holds a heap object, and
an object still on the heap is kept alive by another one on the heap. The eval then panics and names the types:
```cy
type Node:
    next ?^Node

a := ^Node{next: none}
b := ^Node{next: a}
a.next = b
-- End of program: panic: Reference cycle: 2 heap objects are still alive after the program ended: `Node` x2. ...
```
- The objects of the cycle are freed without their `@deinit`, like the objects of any [panic](#deinitializers), and the
  CLI exits with status 1.
- The check counts the objects on the heap once at the end. It costs nothing while the program runs, and it does not say
  where the cycle was made: look for a `^T` field that points back to an owner.
- When only strings or the buffers of lists are left, the message is 'Memory leak: 1 heap object is still alive after
  the program ended: `StrBuffer` x1. ...'. Either a host function did not release a value that it owns, such as a `[]T`
  parameter (`cl_slice_deinit`), or a list or a closure holds itself.
- A spawned thread is checked after its result is destructed. `await` on its `Future` panics with 'Spawned thread
  panicked: Reference cycle: ... after the thread ended: ...'. When the `Future` is dropped without `await`, the cycle
  is freed without a report.

An eval is not checked in these cases:
- Its main locals outlive it or are swept: `persist_main` and `single_run` in `CLEvalConfig`.
- `main` returns a value that owns heap objects, which the VM keeps for the host.
- The heap held objects as the eval started: main locals of an earlier `persist_main` eval, or values the host made.
- The host kept a reference with `cl_thread_retain` during the eval.

Such a host can count what is left with `cl_thread_check_memory` after it released its references.

> _Background._ A collector that traces the heap was considered and rejected: it would release values at a time that the program does not decide, which conflicts with deinitializers. What remains is a report. An object that is still on the heap when the program ends can only be kept by a cycle.

## Manual memory.
Memory can be managed by hand with pointers. This memory is not tracked: the compiler and the runtime do not check its lifetime or its bounds.

### Pointers.
See [FFI / Pointers](#pointers-1).

### Memory allocations.
`alloc` allocates memory with the default allocator and `free` returns it. Both are unsafe. `alloc(T)` returns a `Ptr[T]` to one value and `alloc(T, n)` returns a `PtrSpan[T]` of `n` values. The memory is not initialized:
```cy
p := alloc(int)
p.* = 5
print(p.*)         --> 5
free(p)

s := alloc(int, 4)
s[0] = 3
print(s[0])        --> 3
print(s.len())     --> 4
free(s.ptr)
```
A negative length panics, and a length of zero returns an empty span without an allocation. `free` does not run a `@deinit`, and using the memory after `free` is undefined.

An embedding host can reject raw pointers in scripts with the `deny_raw_ptrs` compile option (see [Denying raw pointers](#denying-raw-pointers)).

# Error handling.
<table><tr>
<td valign="top">

* [Errors.](#errors)
  * [`error` literal.](#error-literal)
  * [`error` set type.](#error-set-type)
* [Results.](#results)
  * [Unwrap or rethrow.](#unwrap-or-rethrow)
  * [Unwrap or default.](#unwrap-or-default)
  * [Unwrap or guard.](#unwrap-or-guard)
  * [Unwrap block.](#unwrap-block)
</td><td valign="top">

* [Panics.](#panics)
* [Stack traces.](#stack-traces)
</td>
</tr></table>

[^top](#table-of-contents)

> _Background._ Cyber 0.3 had `throw` and `try`/`catch`. Errors are now values, as in Zig: every place where control can leave a function is marked with `!` in the source, so a value is deinitialized where the code shows it. A `try` block is a compile-time rewrite of the `!` that are written in its body, close to `do`/`catch` in Swift. It does not catch what fails deeper in a call. Error sets (`E!T`) came with 0.5.5, after a misspelled `error.NotFoud` compiled into a branch that never ran.

## Errors.
An `error` is a copyable value that should be handled at the call site or bubbled up.

### `error` literal.
An error value can be constructed from an `error` literal:
```cy
err := error.Oops
```

`error` values can be compared using the `==` operator:
```cy
if err == error.Oops:
    handle_oops()
```

An `error` is not a number and does not convert to `int` by itself. A function that can fail needs `!int` (or `E!int`) as its return type. With a plain `int` the `return` is a compile error:
```cy
fn port(s str) -> int:
    if s == '':
        return error.Empty      -- error: Expected type `int`, found `error`.
    return 80
```

An `error` value holds only its name, and it does not carry a payload. To return details with a failure, return a struct or a choice type that describes it. You can also fill a value that the caller passes in, as the standard modules do with a `Diag` (`json.parse(s, &&diag)`).

### `error` set type.
An error set type lists the error names that a value can have. It is declared with `case` lines, like an enum:
```cy
type FsError error:
    case NotFound
    case PermissionDenied

err := FsError.NotFound
print(err == error.NotFound)    --> true
```

A set is only a list of names, not a new namespace: `FsError.NotFound` is the value `error.NotFound`, and two sets can have the same name. A value of a set is an `error` at runtime, so it prints, compares and sends like one. A set needs at least one name, a name cannot be listed twice, and a case has no payload.

`||` combines two sets into a set that has the names of both. A name that is in both counts once, and sets with the same names are the same type, in any order. You name a union with a type alias:
```cy
type ParseError error:
    case Syntax
    case NotFound

type LoadError = FsError || ParseError
```
Both operands of `||` must be error sets or `error`: `FsError || int` is a compile error. `error` is the open set of every name, so a union with it is `error`. For example, `(TimeoutError || E)!T` of a generic function is an open `!T` when `E` is `error`.

A union prints as the first alias that names it (`LoadError`), and as its sets when no alias does (`FsError || ParseError`). A set of another module prints with the module (`json.Error`).

A value converts implicitly to a set that has all of its names, to `error`, and to an option of those (`?error`):
```cy
var wide LoadError = FsError.NotFound
var any error = wide
```
The other way is a compile error, because an `error` can hold any name. The error for `var e FsError = any` says to pick a name of `FsError` with a `switch` instead. Where a set is expected, `error.X` must be one of its names, so `var e FsError = error.Syntax` is a compile error that lists the names of `FsError`.

Where a set is expected, you can write a name as a dot literal, like a case of an enum: `.NotFound` is `error.NotFound`. It works for a variable, an argument, a field, a comparison with a value of the set, a `case` and the `return` of a function that returns `E!T` or `?E`:
```cy
var e FsError = .NotFound
print(e == .PermissionDenied)    --> false

fn open(path str) -> FsError!str:
    if path.len() == 0:
        return .NotFound
    return path
```
In `E!T`, `.X` is a name of `E` or a member of `T` (`return .point` for a `LoadError!Shape`). A name that is in both is a compile error that asks for `error.X` or `T.X`.

An open `error` or `!T` can hold any name, so a dot literal does not infer one, since a typo would not be caught. `return .NotFound` in a function that returns `!int` is a compile error that asks for `error.NotFound`.

A comparison of a value of a set with a name that is not in the set is a compile error, since it would always be false. The name can be on either side. This catches a typo in the name of an error:
```cy
_ = read(path) !else |err|:
    if err == error.NotFoud:    -- CompileError: `error.NotFoud` is not in the error set `FsError`, ...
        ...
```
Two values of different sets, or a set and `error`, are compared as the wider of the two types, and so are two results of the same payload type. The branches of an `if` expression take the wider type the same way.

A `switch` on a value of a set checks its cases against the set. A `case` with a name that is not in the set, or with a value that is not an error, is a compile error. A `switch` that names every case does not need an `else`. One that misses a name and has no `else` is a compile error that lists the missing names:
```cy
fn describe(err FsError) -> str:
    switch err:
        case .NotFound:
            return 'missing'
        case .PermissionDenied:
            return 'denied'
```
`case error.NotFound` and `case FsError.NotFound` are the same case. An `else` after every name is a compile error, like for an enum.

An `else` that takes some names is allowed, but a name that the set gets later goes there too, unchecked. `cyber-lsp` marks such an `else` with a hint. The quick fix of the hint writes the names that the `else` takes (`else:` becomes `case .Busy, .Denied:`). An `else` that takes more than three names gets no hint, since handling a few names of a large set (`os.Error`) and leaving the rest to `else` is the usual way.

Generic code sees a value of a set as an `error`: a `%T` parameter that takes one is bound to `error`.

### OS errors.
A failed OS call in `os` returns one of a fixed set of error names, the same on every platform. They are the [error set](#error-set-type) `os.Error`, and the functions of `os` that call the OS return `os.Error!T` (`os.open_file`, `os.cwd`, `File.read_all`, ...):

| Error | Cause (POSIX / Windows) |
|---|---|
| `NotFound` | `ENOENT` / `ERROR_FILE_NOT_FOUND`, `ERROR_PATH_NOT_FOUND` |
| `PermissionDenied` | `EPERM`, `EACCES` / `ERROR_ACCESS_DENIED`, `ERROR_SHARING_VIOLATION` |
| `AlreadyExists` | `EEXIST` / `ERROR_ALREADY_EXISTS`, `ERROR_FILE_EXISTS` |
| `NotADirectory`, `IsADirectory`, `DirectoryNotEmpty` | `ENOTDIR`, `EISDIR`, `ENOTEMPTY` / `ERROR_DIRECTORY`, `ERROR_ACCESS_DENIED` for opening a directory as a file, `ERROR_DIR_NOT_EMPTY` |
| `NoSpace`, `ReadOnly`, `NameTooLong`, `TooManyOpenFiles`, `Busy`, `CrossesDevices` | `ENOSPC`, `EROFS`, `ENAMETOOLONG`, `EMFILE`, `EBUSY`, `EXDEV` and the Windows codes of the same causes |
| `Interrupted`, `WouldBlock`, `TimedOut`, `BrokenPipe`, `ConnectionRefused` | `EINTR`, `EAGAIN`, `ETIMEDOUT`, `EPIPE`, `ECONNREFUSED` |
| `ConnectionReset`, `AddressInUse`, `Unreachable` | `ECONNRESET`, `ECONNABORTED`, `ENOTCONN` / `EADDRINUSE` / `ENETUNREACH`, `EHOSTUNREACH`, `EADDRNOTAVAIL`, and the `WSAE...` codes of the same causes |
| `HostNotFound` | a name without an address (`getaddrinfo`: `EAI_NONAME`, ... / `WSAHOST_NOT_FOUND`, ...) |
| `OutOfMemory`, `InvalidArgument`, `Unsupported` | `ENOMEM`, `EINVAL`, `EBADF`, `ENOSYS`, ... |
| `Unknown` | any other code |

```cy
use os

fn load_config() -> os.Error!str:
    data := os.read_file_bytes('config.txt') !else |err|:
        if err == error.NotFound:
            return ''
        return err
    return str(data)
```
Since the set is closed, a comparison with a name that `os` does not return (`err == error.FileNotFound`) is a compile error, and a `switch` over the names of `os.Error` needs no `else`. A function that returns `os.Error!T` passes on the errors of the calls with `!`. `os.read_file` returns `(Utf8Error || os.Error)!str`: when the contents are not valid UTF-8, the error is `error.Unicode`.

`os.last_os_error()` gives the code of the last failed OS call (`errno`, or `GetLastError` on Windows). `os.from_errno(code)` and `os.from_win32_error(code)` convert a code to its name, for example after a call through the C FFI. A code without a name, or one outside the range of the C type (`int`, `DWORD`), is `error.Unknown`. Both functions return an `os.Error` value, as `os.last_error()` does, so a function that returns `os.Error!T` can return it as it is.

`File.read(buf [&]byte)` and `File.write(buf [&const]byte)` implement `io.Reader` and `io.Writer`, whose results are the open `!int`. Like the other `File` methods, they return a closed result, `os.Error!int`, which stands for `!int` ([variance](#variance-of-error-sets)).

## Results.
A result value forces the call site to unwrap it in order to use the payload.

A result type is a choice type that holds either an `error` or a payload.
It is denoted as `!T` where `T` is the payload type. `!T` is open: its error can have any name.

`E!T` is a closed result: its error is one of the names of the [error set](#error-set-type) `E`. `E` must be an error set or `error`: `Result[int, str]` is a compile error. A closed result has the same layout as `!T`, and only the compiler checks the set.

Write a union of sets in a result type in parentheses, since `A || B!T` would read as `A || (B!T)`. `A || B!T` is a compile error that says so:
```cy
fn read(path str) -> FsError!str:
    if path.len() == 0:
        return error.NotFound    -- `NotFound` must be a name of `FsError`.
    if path.starts_with('/root'):
        return FsError.PermissionDenied
    return load_text(path)

fn load(path str) -> (FsError || ParseError)!Config:
    ...
```

A result can be constructed by inferring an error or a payload value:
```cy
var res !str = error.Failed

res = 'abcxyz'
```

In practice, results are typically constructed when returning from a function:
```cy
fn compute(input int) -> !int:
    if input == 42:
        return error.WhyPick42

    return fib(input)
```

A function that can fail but has no payload returns `!void`:
```cy
fn validate(name str) -> !void:
    if name.len() > 64:
        return error.NameTooLong
```

`unwrap_error()` returns the error of a result and panics when the result holds a payload. It is for a test, or for a place that knows the call failed:
```cy
print(os.cmd({'false'}).run().unwrap_error())   --> error.ExitStatus
```

A closed result converts implicitly to a result with a larger set or to the open `!T` of the same payload type: `FsError!str` to `LoadError!str` or `!str`. An open `!T` does not convert to `E!T`, and neither does an `error` or a set with a name that is not in `E`. In a function that returns `E!T`, `return err` needs `err` to be of `E` or of a set inside it.

A value of `error` or of an error set is always the error case of a result, even when the payload type is an error set. In `fn f() -> ParseError!FsError`, `return FsError.NotFound` is a compile error, and an error that `!` or `return err` passes on is never a payload. To return an error value as data, return a struct that holds it.

Only the declared return type gives a function its set: the set is not inferred from the body. An expression lambda without a declared return type returns the type of its body, including a closed result: `fn(s str) => int.parse(s)` is a `fn(str) -> ParseIntError!int`. A `!` in the body of such a lambda makes it return an open `!U`.

#### Variance of error sets.
The type of a function value or a trait method includes the set. Where one function stands for another, the error sets follow these rules:

* The return type is covariant: a function that returns a smaller set stands for one that returns a larger set or an open `!T`. Every error the function returns is still one that the caller expects.
  * A `fn(str) -> FsError!str` can be assigned to or passed as a `fn(str) -> LoadError!str` or a `fn(str) -> !str` (also `Func[...]` and `&OpaqueFunc[...]`).
  * A trait method `fn fetch(path str) -> !str` can be implemented by a method that returns `FsError!str`. For example, `os.File.read` returns `os.Error!int` and implements `io.Reader.read`, which returns `!int`.
* A parameter is invariant: a parameter type `E!T` must match exactly. A covariant parameter would let a caller pass names that the function does not handle. A contravariant parameter would let a function that takes `(A || B)!int` stand for a `fn(A!int) -> int`. That would be sound, but it is not done: results are rarely parameters, and an exact match keeps overloads simple.
* A set inside another type is invariant: `[]FsError!str` is not a `[]!str`, and `Box[FsError!int]` is not a `Box[!int]`. A container can be written through, and a write of another name would break the set of the container.

```cy
type FsError error:
    case NotFound

fn read(path str) -> FsError!str:
    return path

var f fn(str) -> !str = read       -- The return type is covariant.
var g fn(str) -> FsError!str = f   -- Error: an open `!str` does not stand for `FsError!str`.
```

A parameter type `E!%T` (also `?E!%T` and `(A || B)!%T`) infers `T` from the payload of a result argument, and that argument must convert to `E!T`. `T` is also inferred inside type arguments and element types: `fn un(b Box[A!%T]) -> T`, `fn first(xs []A!%T) -> T`. There the set of the argument must be `A` (`Box[B!int]` is a type error).

A parameter type `%E!%T` infers the set too: `E` is the set of the result argument, or `error` for an open `!T`. With it, a function that takes a function and returns what it returns keeps the set of the caller's function. A caller with a closed set can then return it with `!`, and the other parameters can use `E`:
```cy
fn attempt(f fn() -> %E!%T, on_err fn(E) -> T) -> T:
    return f() !else |err|:
        return on_err(err)

fn read() -> FsError!str:
    return error.NotFound

text := attempt(read, |err| if (err == .NotFound) '' else 'other')
```
`E` of `on_err` is `FsError` here, so `err == .Missing` would be a compile error.

The set that a lambda without a declared result type gives comes from its body:
* `|_| read()` is a `FsError!str`.
* A lambda that does not fail is an open `!T`.
* A block lambda whose first `return` is `return error.X`, or that fails with a `!`, is an open `!T` too.
* A block lambda whose first `return` value is a `FsError!str` keeps that set for its other `return`s.

`E` can be used only by the parameters after the one that binds it. In a parameter before it, `E` is a compile error ('Cannot find the symbol `E`.'). A function passed for a parameter that uses `E` takes that set exactly, like any parameter type of a function value ([variance](#variance-of-error-sets)): a `fn(e error) -> bool` does not stand for a `fn(FsError) -> bool`.

`%E` is also inferred through a type alias (`type Op[E Any, T Any] = fn() -> E!T` and `f Op[%E, %T]`), and in a parameter of a function type (`f fn(%E!int) -> int`). [`retry.run`](#retrying-and-repeating) is written this way.

### Unwrap or rethrow.
The `!` postfix operator unwraps a result's payload or rethrows the error:
```cy
data := os.read_file('data.txt')!
```
In the main block, a rethrow results in a thread panic. Inside a [`try` block](#unwrap-block), a rethrow jumps to the block's `else` instead.

Inside a function, a rethrow bubbles up the error to the caller. So the function must have a `!T` (or `error`) return type:
```cy
fn content_length(path str) -> !int:
    data := os.read_file(path)!
    return data.len()
```
In a function that returns a closed `E!T`, the errors of the unwrapped result must be in `E`. A result of another set with names that `E` does not have, or an open `!T`, is a compile error that names the missing names. Handle the errors in place with `!else` or `try`, add the names to `E`, or declare the function `-> !T`:
```cy
fn load(path str) -> LoadError!int:
    data := read(path)!          -- FsError is in LoadError.
    return parse(data)!          -- ParseError is in LoadError.
```
In a function that returns another type, `!` is a compile error that names the return type and the two fixes: declare the function `-> !T`, or handle the error in place with `!else` or a `try` block.

`.!` unwraps a choice case (`s.!line`), not an option or a result. `x.!` with no case name is a parse error that names `.?` for an option and `f()!` for a result.

A result cannot be printed before it is unwrapped. `print(os.read_file(path))` and `'%{os.read_file(path)}'` are compile errors that say to unwrap it with `!` or to handle the error. Generic code (a `%T` parameter that is a result) prints the payload or the error.

### Unwrap or default.
The `!else` expression either unwraps a result's payload or defaults to a value:
```cy
res := do_something() !else 0
```

A default of `none` turns the error into an option: `x !else none` is a `?T` of the payload `T`, so a function that returns `?T` passes on a failed parse as `none`:
```cy
fn parse_port(text str) -> ?int:
    return int.parse(text) !else none

port := int.parse('80') !else none   -- `?int`
```

The default case can be implemented in a block:
```cy
res := do_something() !else:
    panic('Failed.')
```

The error value can be captured:
```cy
res := do_something() !else |err|:
    panic('Failed with %{err}')
```
The capture has the error type of the result: the set `E` of an `E!T`, or `error` of an open `!T`.

Like `?else`, one `return`, `break` or `continue` can follow on the same line without `:`:
```cy
n := int.parse(s) !else return 0
data := os.read_file(path) !else |err| return err
```

An `if` expression that picks one of two calls with the same result type takes one `!else` for both. Put the `if` in parentheses (`examples/text_diff.cy`):
```cy
fn read(file str) -> str:
    text := (if (file == '-') os.read_stdin() else os.read_file(file)) !else |err|:
        panic('%{file}: %{err}')
    return text
```

An `!else` block that gives a value cannot reach its end, since the code after it needs the value. The block must end with `return`, `panic`, `break` or `continue`.

A call with no value (`!void`) on a line of its own is a statement, and there the block may reach its end. The program then goes on after the block, as after a `try` block. Such a block handles one failure and moves on:
```cy
for paths |p|:
    os.remove_file(p) !else |err|:
        if err != error.NotFound:
            eprint('Could not remove `%{p}`: %{err}')
print('done')
```
To handle the failures of several statements in one place, use the [unwrap block](#unwrap-block).

### Unwrap or guard.
An `!else` block that captures the error is a guard: it handles the failure and leaves the function, and the code after it sees the payload:
```cy
fn load(path str) -> !Config:
    data := os.read_file(path) !else |err|:
        eprint('Cannot read %{path}: %{err}')
        return err

    return parse(data)
```
The block can return another error or a value of the function's return type. In a loop it can end with `break` or `continue`. There is no separate guard statement.

### Unwrap block.
Sometimes it is useful to handle every rethrow of a block in one place. A `try` block runs its body. When a `!` in the body meets an error, execution jumps to the `else` block with that error instead of rethrowing or panicking:
```cy
try:
    res := do_something()!
    do_even_more_things(res)!
    validate(res)!
    print('Success.')
else |err|:
    print('Failed with %{err}.')
```

Only the `!` operator in the body is redirected. `!else`, `return error.X`, a `Result` value that is not unwrapped, and panics keep their meaning. Since errors are values, nothing is thrown at runtime: the compiler lowers the block to a branch on each `!`.

The capture `|err|` is optional. Its type is the union of the error sets of the `!`s in the body, or `error` when one of them unwraps an open `!T`.

When the body reaches its end, the `else` block is skipped. Both paths continue after the `try` statement, so unlike an `!else` block, the `else` block does not have to end with `return` or `panic`:
```cy
var count int = 0
try:
    count += parse(a)!
    count += parse(b)!
else:
    count = -1
print(count)
```

The body is its own scope. Variables declared in it are not visible after the block, and they are destructed before the `else` block runs when a `!` fails.

In a function, a `!` inside a `try` body does not require a `Result` return type:
```cy
fn content_length(path str) -> int:
    try:
        return os.read_file(path)!.len()
    else:
        return 0
```

Nested `try` blocks are resolved from the inside out. A `!` inside the `else` block belongs to the enclosing `try`, or to the function when there is none. A lambda declared in the body has its own rules: its `!` follows the lambda's return type.

An expression lambda without a declared return type (`fn(x str) => expr`, `|x| expr`) takes its return type from its body:
* A `!` in the body that leaves the lambda makes the return type `!U`, where `U` is the type of the body. `fn(x str) => int.parse(x)!` is a `fn(str) -> !int`, the same as the declared `fn(x str) -> !int => int.parse(x)!`.
* A body that is a `!T` or an `error` already keeps its type.
* For a function type that infers its result (`f fn(T) -> %U`), `U` is bound to that return type: `map(items, |x| int.parse(x)! * 2)` returns a `[]!int`.
* A `return` in the body (in an `!else:` block) returns the type of the body, and its value is checked against that type. `fn(x str) => int.parse(x) !else:` with `return 0` in the block is a `fn(str) -> int`.

## Panics.
The builtin `panic` is a fail-fast mechanism to quickly exit the current thread with an error message:
```cy
panic('oops')
```
Panics cannot be caught. Once `panic` is invoked, the current thread stops execution and begins to unwind its call stack. Afterwards, the thread cannot be used and transitions to a panic state.
If the main thread panics, the program aborts without unwinding other child threads.

A panic of a spawned thread reaches the thread that awaits its `Future`: `await` panics with 'Spawned thread panicked: <message>'. [`outcome`](#how-a-future-ended) gives the panic as a value instead.

A panic reports the [stack trace](#stack-traces) automatically to the console.

## Stack traces.
The builtin `stack_trace()` and `stack_trace_info()` are used to obtain the stack trace info at any point in the program:
```cy
fn some_nested_func():
    -- Prints the stack trace summary.
    print(stack_trace())

    -- Provides structured info about the stack trace.
    info := stack_trace_info()
    print(info.frames.len())
```

# Concurrency.

<table><tr>
<td valign="top">

* [Overview.](#overview)
* [Threads.](#threads)
  * [Spawn threads.](#spawn-threads)
  * [Globals and threads.](#globals-and-threads)
  * [`Sendable` values.](#sendable-values)
  * [Worker threads.](#worker-threads)
  * [Growable stacks.](#growable-stacks)
  * [Fuel and interrupts.](#fuel-and-interrupts)
* [Futures.](#futures)
  * [Future `await`.](#future-await)
  * [How a future ended.](#how-a-future-ended)
  * [Waiting for the first future.](#waiting-for-the-first-future)
  * [Waiting for all futures.](#waiting-for-all-futures)
  * [Waiting with a time limit.](#waiting-with-a-time-limit)
  * [Resolving futures.](#resolving-futures)
* [Fibers.](#fibers)
  * [Creating fibers.](#creating-fibers)
  * [`suspend` and `resume`.](#suspend-and-resume)
  * [Sharing state.](#sharing-state)
  * [`fiber` blocks.](#fiber-blocks)
  * [Fiber entry rules.](#fiber-entry-rules)
  * [`await` in a fiber.](#await-in-a-fiber)
  * [Sleeping in a fiber.](#sleeping-in-a-fiber)
  * [Waiting for fibers.](#waiting-for-fibers)
  * [Fiber panics.](#fiber-panics)
</td><td valign="top">

* [Structured concurrency.](#structured-concurrency)
  * [`scope` block.](#scope-block)
  * [Scope errors.](#scope-errors)
  * [Scope borrows.](#scope-borrows)
  * [Scope deadlines.](#scope-deadlines)
  * [`Scope` type.](#scope-type)
* [Cancellation.](#cancellation)
  * [`cancel`.](#cancel)
  * [Destructing a fiber.](#destructing-a-fiber)
* [Generators.](#generators)
  * [Generator rules.](#generator-rules)
  * [Resuming a generator.](#resuming-a-generator)
  * [Taking the first values.](#taking-the-first-values)
  * [Collecting the values.](#collecting-the-values)
  * [Ending a generator.](#ending-a-generator)
* [Planned concurrency features.](#planned-concurrency-features)
</td>
</tr></table>

[^top](#table-of-contents)

## Overview.
Cyber has three units of concurrency. They differ in what they share and in who decides when they run:

| | Runs | Memory | Gives up control | Result |
| --- | --- | --- | --- | --- |
| [Thread](#threads) | In parallel, on a worker thread. | Its own heap. Values are sent. | Never. The runtime schedules it. | `Future[T]` |
| [Fiber](#fibers) | Interleaved on the thread that resumes it. | The heap of its thread. | At `suspend` and at `await`. | None. It writes to shared state. |
| [Generator](#generators) | Inside the call to `next`. | The heap of its thread. | At `yield`. | The yielded values. |

A [`Future`](#futures) is the result of work that is not done yet, and `await` waits for it. What `await` does depends on where it is called: in the main block and in a spawned thread it blocks, and inside a fiber it suspends only that fiber.

Threads do the CPU bound work and fibers keep several waits in progress on one thread. A [`scope` block](#scope-block) starts a group of fibers and threads and ends when all of them are done:
```cy
fn fib(n int) -> int:
    if n < 2:
        return n
    return fib(n - 1) + fib(n - 2)

fn main() -> !void:
    scope |s|:
        a := s.spawn(fib, {20})
        b := s.spawn(fib, {25})
        -- Both threads run at the same time, with the body.
        print('%{a.await()} %{b.await()}')     --> 6765 75025
    -- Every thread of the block ended here.
```

> _Background._ Cyber 0.3 used one fiber with its own stack for everything. The roles are now split: a generator produces values, a fiber waits, and a thread runs in parallel. Threads have separate heaps and values are copied between them, the model of Erlang processes and JavaScript workers, so two threads never race on a managed value. There is no `async` marking: `await` means "pause the current context until this is done" wherever it is written. A `scope` block waits for what it started on every way out, as in Trio, Swift and Kotlin.

## Threads.
Threads are light-weight virtual threads that have their own execution context and heap memory. The program can spawn many threads, but only some of them can run in parallel, depending on the operating system and the number of CPU cores.

Threads are isolated from one another. Values are sent to a thread as the arguments of `spawn` and come back as the result of its future. Only a global without heap values is shared, see [Globals and threads](#globals-and-threads).

### Spawn threads.
`spawn` followed by a function call creates and starts a new thread. The arguments are evaluated and sent now, and the function is called on the new thread:
```cy
task := spawn fib(40)

fn fib(n int) -> int:
    if n < 2:
        return n
    return fib(n - 1) + fib(n - 2)
```

`spawn` takes the first call only, so `spawn fib(40).await()` waits for the thread, like `(spawn fib(40)).await()`. A prefix operator takes the whole term: `-spawn fib(40).await()` is `-(spawn fib(40).await())`. `fiber` is read the same way.

The entry point can be a lambda in a variable:
```cy
inc := fn(n int) -> int => n + 1
print(spawn inc(3).await())    --> 4
```
It cannot capture variables. A lambda that uses a local of the spawning function is the compile error 'A closure cannot be the entry of `spawn`, because what it captures stays with this thread. Pass the values as arguments of a function instead.'. A closure can be an argument: `spawn call(f, 3)` with `fn call(f Func[fn(int) -> int], n int) -> int`.

An overloaded function is chosen by the number of arguments. With `fn get(url str)` and `fn get(url str, opts Options)`, `spawn http.get(url)` runs the first. The types of the arguments do not decide, because the arguments are sent after the function is chosen. Two overloads that take the same number of arguments are therefore the compile error '`spawn show(..)` cannot choose between the overloads of `show` that take 1 argument. ...' Spawn a function of your own that calls the overload you need.

A method is named through its type, with the receiver as the first argument: `spawn Job.run(job)`. `spawn job.run()` is a compile error. An entry function that takes a borrow (`&T`) is a compile error too, because the arguments are sent to the new thread.

`spawn` returns a `Future[T]`, where `T` is the return type of the entry function. The `Future` contains the asynchronous result of the new thread. If the runtime could not dispatch the thread, a panic is raised.

The `Future` is the only handle to a thread of `spawn`. The script cannot stop the thread. How the thread ended is told by [`outcome`](#how-a-future-ended). To keep a thread inside a block, start it with [`s.spawn`](#threads-in-a-scope). The block then waits for the thread. After an error or at a deadline, the block cancels the thread at a point where the thread waits.

The result stays in the heap of the spawned thread until `await` copies it to the awaiting thread. When a `Future` is dropped without `await`, the spawned thread and its result are freed when the thread ends. The thread still runs to its end, even when it had not started yet: `_ = spawn log(msg)` runs `log`. Threads that are still running or queued when the program ends are stopped.

### Globals and threads.
A global whose type holds heap values (`str`, `[]T`, `Array[T]`, `Map[K, V]`, `^T`, a struct with such a field) belongs to the main thread. A spawned thread that reads or writes it panics with 'A spawned thread cannot use the global `names`. A global that holds heap values belongs to the main thread. Pass the value as an argument of `spawn`, and send the result back through the future.'

The check is at run time, so it also covers a function that the thread reaches through other calls. Without the check, the thread would race the main thread on the global's buffer and reference counts. A value that the thread stored in the global would live in the thread's heap, which is freed when the thread ends.

A global without heap values (`int`, `float`, `bool`, a struct of numbers) is shared: both threads read and write the same memory, with no lock. Values that should not be lost go back through the `Future`:
```cy
global names []str = {'a', 'bc'}
global calls int = 0

fn total(list []str) -> int:
    calls += 1
    sum := 0
    for list |&s|:
        sum += s.len()
    return sum

print(spawn total(names).await())    --> 3
```
A `Ptr[T]` is not checked. A raw pointer to a global that a thread receives as an argument, or a `Ptr[T]` global, reaches the main thread's memory without the check.

The destructor of a thread's result runs on that thread too. A `@deinit` that uses a global of the main thread panics there, and `await` panics with 'Spawned thread panicked: The result's destructor panicked: A spawned thread cannot use the global `log`: ...'. A future that is dropped without `await` drops the result without a message.

### `Sendable` values.
A value can be transferred from one thread to another only if its type implements `Sendable`.

Threads share no memory, so a thread gets its own copy of what it works on. `Sendable` is the rule for what `spawn` can copy. It is what makes threads safe without locks: no two threads can reach the same managed object, so they cannot race on one, and a panic ends only its own thread until an `await` of its future raises it again. Only a global of numbers and a raw `Ptr[T]` are shared ([Globals and threads](#globals-and-threads)). Python gets the same isolation from processes and pickling, and Erlang from messages that copy.

Use it for:
* Computing on all CPUs. Split the input into shares, send each share to a thread, and add up the results. `examples/tree_size.cy` adds up a directory tree this way.
* Running code that may panic apart from the rest, and turning its panic into a value with [`outcome`](#how-a-future-ended) (`http_server.serve_parallel` does this for each request).
* Handing a resource, such as an `os.File` or a socket of `net`, to the thread that works on it.

To wait for many sockets, programs or timers, use [fibers](#fibers) instead: they run on one thread, share its memory and copy nothing.

Write the entry function as a function from its inputs to its result:
```cy
fn count_words(lines []str, word str) -> int:
    n := 0
    for lines |line|:
        n += line.count(word)
    return n

lines := []str{'a b a', 'b a', 'a', 'c d'}
var parts []Future[int] = {}
for 0..2 |i|:
    parts += spawn count_words(lines[i * 2..i * 2 + 2], 'a')    -- Two lines for each thread.
total := 0
for Future.await_all(parts) |n|:
    total += n
print(total)    --> 4
```

Keep in mind:
* A sent value is a copy. A change that the thread makes to it, also through a box `^T` or what a closure captured, is not seen by the sender. Return what the thread found as its result. A box that the thread returns is a new object too, not the one that was sent.
* Sending costs time and memory in proportion to what the value reaches: every element of a list, every box of a graph, and every value that a closure captured, again for each `spawn`. The result is copied too, by the first `await`. Send each thread its share, not the whole input, and return a summary rather than the data.
* Two references to one box arrive as one object only within one transfer: the arguments of one `spawn`, or one result. Two `spawn`s that take the same box give each thread its own copy.
* A `NoCopy` value, such as a `Map`, an `Array` or an `os.File`, moves into the call (`spawn total(move counts)`), and the sender cannot use it afterwards.
* What a trait object `^Dyn[T]` or a closure holds is known only at runtime. A value in it that cannot be sent is a panic where it is sent, at `spawn` for an argument and at `await` for a result, not a compile error, so run that path once in a test.
* A spawned thread cannot use a global that holds heap values ([Globals and threads](#globals-and-threads)). Pass the value as an argument.
* More threads than CPUs do not compute faster: the rest wait in a queue ([Worker threads](#worker-threads)).

The arguments of `spawn` and the return value of the entry function are sent. These types can be sent:
* Integers of any width: `int`, `i8`, `i16`, `i32`, `byte`, `r16`, `r32`, `r64`.
* `bool`, `float`, `f32`, `symbol`, `error` and enums.
* `str`. The string is copied to the receiving thread.
* `[]T` if `T` can be sent. The slice and its elements are copied. A sub-slice sends its own elements alone, and two slices that shared a buffer get a buffer each.
* A function pointer and a `Ptr[T]`, as they are. The address is sent, not the memory that it points to.
* A struct without references is sent as its bytes.
* A struct whose fields can all be sent, when it is not declared `NoCopy` and has no `@deinit`. Each field is sent. A struct that is `NoCopy` only through a field, such as one with a `Map` field, is sent this way too.
* `Map[K, V]` if `K` and `V` can be sent. The keys and the values are copied. A `Map` is `NoCopy`, so an argument moves into the call (`spawn total(move counts)`).
* `Array[T]` and `Heap[T]` if `T` can be sent. The elements are copied, and a heap keeps its order. Both are `NoCopy` and move into the call like a `Map`.
* A vector `[N]T` and a partial vector `[..N]T` if `T` can be sent. Each element is sent, and a partial vector sends the elements up to its length. A vector without references is sent as its bytes. A vector of `NoCopy` elements, such as `[2]Map[str, int]`, moves into the call like a `Map`.
* A struct that declares a `@send` method. The thread gets what `@send` returned. A `NoCopy` struct is moved into the call with `move` (`spawn serve(move server)`), and the original is destroyed when it has been sent.
* `?T` and `!T` if `T` can be sent.
* A box `^T` if `T` can be sent. The thread gets a new object, a copy in its own heap: the two threads do not share the object, and a change on one thread is not seen on the other. Within one `spawn`, all its arguments together, or within one result, a box that is reached twice gets the same copy, so references that shared one object still share one object there (see below).

A list of records goes to a thread and comes back without more code:
```cy
type Found:
    port int
    name str

fn scan(ports []int) -> []Found:
    var res []Found = {}
    for ports |p|:
        res += Found{port: p, name: 'port %{p}'}
    return res

print(spawn scan({22, 80}).await()[1].name)    --> port 80
```

An `os.File` moves to the thread that works on it, and a file can come back as the result:
```cy
use os

fn write_log(f os.File, lines []str) -> !void:
    for lines |line|:
        f.write_all(line + '\n')!

f := os.create_file('out.log')!
done := spawn write_log(move f, {'one', 'two'})
done.await()!
```
The thread gets a new handle to the same open file at the same position, and closes that handle when it is done or panics. The thread that sent the file cannot use it afterwards. A panic of the sending thread leaves the file open for the other thread.

`s.spawn(func, {args})` of a `scope` block takes and returns the same values. A `NoCopy` value is moved into the tuple: `s.spawn(serve, {move conn})`.

Sending another type is a compile error that names the type and tells what can be sent, such as 'Expected sendable: `Node`. ...' for a struct with a `^void` field. The arguments and the result follow the same rules. A type that holds itself through a slice, an `Array`, a `Map` or an option (`Tree{kids []Tree}`) can be sent, and so can types that hold each other in a ring of any length, as the nodes of a syntax tree do (`Expr`, `Stmt`, `Block`, ...). Each type is checked once, so types that all hold each other check quickly too. A nesting of more than about 19 distinct records (about 30 in a release build) is the compile error 'The calls at compile time are nested too deeply. ...'. A list or a map of values that cannot be sent is refused at `spawn` too, such as 'Expected sendable: `Array[^void]`. ...'.

A trait object `^Dyn[T]` is sent as a new object of the type behind it, so `Array[^Dyn[Handler]]` can be handed to a worker. One object that the arguments reach both as `^S` and as `^Dyn[T]` arrives as one object. That type is known only at runtime: one that cannot be sent panics at `spawn` with 'Expected sendable: `S`. A trait object `^Dyn[...]` or a closure holds it, so `spawn` finds out only at runtime that it cannot send it.'.

A closure `Func[...]` is sent as a new function object that runs the same code, with copies of what it captured. A `^T` that the closure shares with the sending thread is a new box on the other thread, as any box is: a change on one thread is not seen on the other. What a closure captured is known only at runtime: a captured value that cannot be sent panics at `spawn` with 'Expected sendable: `T`. A trait object `^Dyn[...]` or a closure holds it, so `spawn` finds out only at runtime that it cannot send it.'. A function that can hold a borrow (`OpaqueFunc`) cannot be sent.

These cannot be sent:
* A box of a type whose size differs from value to value (one that declares `@size`), `^void`, and a box of a function value (`^Func[...]`). A closure that captured one panics at `spawn`.
* A `RefChild`, whose pointer points into the object of its box.

Boxes keep their sharing within one transfer. A ring of boxes is copied as a ring, and the copy ends, although a ring is a bug that the [cycle check](#cycle-detection) reports when the thread that holds it ends:
```cy
type Node:
    v    int
    next ?^Node

type Pair:
    a ^Node
    b ^Node

fn same(p Pair) -> bool:
    p.a.v = 9
    return p.b.v == 9           -- `a` and `b` are one object on this thread too

n := ^Node{v: 1, next: none}
print(spawn same(Pair{a: n, b: n}).await())    --> true
print(n.v)                                     --> 1
```
A long list of boxes is sent by a recursion as deep as the list: a list of about 20000 nodes is fine, and a much longer one can run out of stack ('Stack overflow.'). Keep a long sequence in a slice or an `Array`.

A choice is sent case by case under the rules of a struct: each case payload must be sendable, and a choice with `@deinit` or `NoCopy` needs its own `@send`. Such a `@send` borrows the payload (`case .name |&s| => Kind.name(s.@send(dst))`): a copy of a received result would retain a string in the heap of the other thread. A result type such as `Check` below carries a string out of the thread:
```cy
type Check enum:
    case up str
    case down int

fn check(n int) -> Check:
    if n > 0: return .up('site-%{n}')
    return .down(-n)

print(spawn check(1).await())   --> Check.up('site-1')
```

A struct with a `@send` method is sent with that method. This is the way for a `NoCopy` type or a type with `@deinit` that owns a resource. The method receives the thread that the value is sent to and returns the value for that thread:
```cy
type Point:
    x int
    y int

fn (&Point) @send(dst Thread) -> Point:
    return Point{x: self.x, y: self.y}

fn sum(p Point) -> int:
    return p.x + p.y

print(spawn sum(Point{x: 1, y: 2}).await())    --> 3
```
The method can send its fields with their own `@send` (`self.name.@send(dst)`), or with `dst.send(&self.field)`, which sends any value that `spawn` can send. A box field is sent this way: `self.next.@send(dst)` would call the `@send` of the object's type instead. Boxes that `dst.send` sends within one `spawn` keep their sharing too. A copy that the method drops again is freed in the heap of `dst`, so `_ = dst.send(&self.a)` is safe, only wasted work. Keep the copy only in the value that the method returns, because the thread that runs the method does not own it. When an argument's `@send` of the program kept a copy elsewhere (in a global, or in the payload of the original box), `spawn` panics with 'A `@send` kept a copy that it made for the new thread outside of the value that it returns.'. When the returned value holds a value of the sending thread (`W{s: self.s + '!'}`, the original box itself, or a copy that the method changed with `c += x`), it panics with 'A `@send` put a value of this thread into the value that it returns. Send each part with `dst.send`.'. The new thread does not start then. The `@send` of a result runs on the thread that awaits it, so what it makes there belongs to that thread. It must not keep a value of the finished thread, in the returned value (`R{s: self.s}`) or in a global, and must not change one (`self.b.s = ...`): `await` panics with 'A `@send` of a result kept or changed a value of the spawned thread. Send each part with `dst.send`, and change only the copy.'. The awaiting thread panics then, also in `outcome`, and the finished thread is kept until the program ends, because the awaiting thread may hold its values. The check walks the result before and after the copy, only for a result type that reaches a `@send` of the program, a trait object or a closure. The check runs only for a `spawn` whose arguments reach a `@send` of the program, so other spawns cost nothing. Calling `dst.send` with a thread kept from an earlier `@send` is the panic '`Thread.send` is called outside of a `@send` that `spawn` runs.'. It cannot `suspend` or `await` in a [fiber](#fibers), which is a panic. When a fiber receives the value as the result of a thread, another fiber could then take the same result. When `spawn` sends an argument, the new thread has not started, and a fiber that stopped there would keep it.

A resource that the method makes is counted to the thread that runs the method, which is the sending thread. A panic of that thread releases the resource, even though the other thread holds it. So a file or a socket of `net` that the method opens goes on with its own `@send` (`f.@send(dst)`), which counts it to `dst`. An `os.trap` has no such method. When a value makes a trap as it is sent, send it from a thread that does not panic afterwards.

When a panic or a stop comes before the new thread starts, such as a panic of the `@send` of a later argument or the end of the program while a thread is in a `@send`, the values that were already sent are released with the new thread: a file or a socket that they hold is closed.

A borrow cannot be sent: `&T`, `&&T`, `[&]T` and `[&const]T` point into the memory of the sending thread. The arguments of `spawn` that borrow are the compile error 'Cannot borrow a value across threads. ...'.

### Worker threads.
Spawned threads run on a pool of operating system threads, the workers, that belongs to the VM. A worker is started when a thread is spawned and no worker is idle, up to one less than the number of CPU cores, and at least 2. A spawned thread that no worker picks up stays queued. When a thread waits in `await` for a thread that is still queued, it runs that one itself and leaves the others to the workers.

A worker that waits without the CPU does not count against the CPUs. This covers a wait in a socket of `net`, an `http` request or `time.sleep`, and a wait for another thread (`await`, `Future.wait_any`, a `scope`). While threads are queued, another worker starts, up to 256 more than the CPUs. Go starts a thread for a goroutine in a system call in the same way. So 64 threads that each wait on the network take about as long as one.

A C function that waits (`#[extern]`) is marked the same way, with `c.blocking_begin()` before the call and `c.blocking_end()` after it, on the same thread. On the main thread both do nothing.

The WebAssembly builds have no threads: `spawn` is not available there and stops the VM. Fibers, `scope` blocks and generators work on every target.

There is no API to create or to name an operating system thread from a script.

### Growable stacks.
When running on Cyber's VM, threads can grow their stack on demand. The compiler generates pointer layouts that tell the runtime where pointer values are, so that they can be patched with new addresses.

Growable stacks allow threads to be lighter, because a thread can be initialized with a smaller stack and grow it on demand.

A [fiber](#fibers) has a growable stack of its own.

### Fuel and interrupts.
A script cannot limit its own run time, but the host that embeds the VM can. The host gives an eval a number of checkpoints (loop back edges and calls) as fuel, or it interrupts the eval from another thread. See [Limiting an eval](#limiting-an-eval).

A spawned thread that was interrupted or ran out of fuel interrupts the thread that awaits it.

## Futures.
A `Future` is an asynchronous result type. It represents the result of work that will either complete or fail at some point in the future. The current thread can continue execution without waiting for the completion of the `Future`.

A `Future` is not concerned with how the work is accomplished. Futures can represent asynchronous work that is run in parallel or on a single thread. I/O bound work can be delegated to the operating system, and CPU bound work can be run across multiple threads.

`spawn` returns a `Future`, and so does a host function that answers later:
```cy
work := spawn fib(30)
-- `work` is a `Future[int]`. The main block continues while `fib` runs.
print(work.await())    --> 832040
```
There is no asynchronous I/O module and no `async` function. A function that waits, such as `conn.read` or `http.get`, is called the same way everywhere, and the caller chooses the concurrency with `spawn`, a [fiber](#fibers) or a future. In a fiber, such a call suspends only the fiber (see [sockets in a fiber](#sockets-in-a-fiber) and [other waits in a fiber](#other-waits-in-a-fiber)).

Futures can be created with a completed value:
```cy
work := Future.complete(100)
print(work.await())
--> 100
```

A `Future` is a reference to a shared result. A copy of it waits for the same result.

### Future `await`.
`Future.await()` asynchronously waits for a `Future` to complete.

`await` blocks the current thread until the `Future` completes. It can be called from the main thread and from spawned threads.

A result that can be copied comes back from each `await`. A `NoCopy` result, such as a `Map`, an `http.Response` or a record that holds one, moves out of the future. A second `await` of that future panics with 'The result of this future was taken by an earlier `await` or `outcome`.'
```cy
fn count(words []str) -> Map[str, int]:
    var res Map[str, int] = {}
    for words |w|:
        res[w] = (res.get(w) ?else 0) + 1
    return res

counts := spawn count({'a', 'b', 'a'}).await()
print(counts['a'])    --> 2
```

While a thread waits, its place for the CPU goes to another spawned thread, so waiting on nested `spawn` calls does not deadlock the [worker pool](#worker-threads). The waiting thread goes on as soon as the result is there, even when other spawned threads run on. One of those can be a server that waits for what this thread does next:
```cy
use net

fn serve(l net.Listener) -> !str:
    conn := l.accept()!
    return str(conn.read_all()!)

fn quick() -> int:
    return 1

l := net.listen('127.0.0.1', 0)!
port := l.port()
first := spawn quick()
server := spawn serve(move l)
print(first.await())      --> 1
conn := net.connect('127.0.0.1', port)!
conn.write('hi')!
conn.close()
print(server.await()!)    --> hi
```
When more than 256 threads wait at the same time and no worker is left, a waiting thread runs queued threads itself. It then goes on only after the queued thread that it runs has ended.

If the spawned thread panicked, `await` panics with `Spawned thread panicked: <message>`. If the spawned thread was interrupted or ran out of fuel, the waiting thread is interrupted too.

A future that no spawned thread completes can only be completed from outside the running program. It is a future from a host function, or one from `FutureResolver` before `complete`. Awaiting it on the main thread suspends the whole program and returns to the host. The host completes the future and resumes the program at the `await` (see [Suspending an eval](#suspending-an-eval)). This works at any call depth and in a generator body.

Such an `await` behaves differently in these cases:
* Inside a fiber, it suspends the fiber instead (see [Fibers](#fibers)).
* The `cyber` command completes no futures, so there the program ends with `panic: The evaluation was abandoned while it awaited a future.`
* A spawned thread cannot wait for such a future, and neither can a function that a host function called. Both panic.

When `await` returns, the expression evaluates to the completed value of the `Future`:
```cy
a := spawn fib(20)
b := spawn fib(25)
print(a.await() + b.await())    --> 81790
```

`await` can be used in any function, which makes asynchronous functions **colorless**: they do not need a special function modifier. This means that asynchronous work can be wrapped in a synchronous API.

### How a future ended.
`Future.outcome()` waits as `await` does, and returns an `Outcome[T]`: how the work ended. A panic of the spawned thread is a value here, so the thread that waits goes on. Use it for work that must not take the program down with it, such as a request of a server or a job of a queue:
```cy
fn half(n int) -> int:
    if n % 2 != 0:
        panic('odd: %{n}')
    return n / 2

for {4, 3} |n|:
    switch (spawn half(n)).outcome():
        case .done |res|:       print('half is %{res}')
        case .panicked |msg|:   print('failed: %{msg}')
        case .cancelled:        print('cancelled')
--> half is 2
--> failed: odd: 3
```
* `.done` has the result. An error that the function returned (`!T`) is a result too, so an expected failure and a panic stay apart: `case .done |res|: n := res !else |err|: ...`. The case has no payload for a function that returns nothing.
* A `NoCopy` result of `!T` cannot be copied out of `res`. Move it out of the outcome instead:
  ```cy
  fn index(words []str) -> !Map[str, int]:
      if words.len() == 0: return error.Empty
      var res Map[str, int] = {}
      for words |w|: res[w] = w.len()
      return res

  o := (spawn index({'a', 'bcd'})).outcome()
  switch o:
      case .done:
          m := (move o.!done) !else |err|:
              panic('%{err}')
          print(m['bcd'])    --> 3
      case .panicked |msg|: print(msg)
      case .cancelled: pass
  ```
* `.panicked` has the message of the panic, without its stack trace. A thread that left a [reference cycle](#cycle-detection) and a result whose `@deinit` panicked are this case too.
* `.cancelled` is a thread that its [scope](#threads-in-a-scope) cancelled.

A thread that was interrupted or ran out of fuel stops the waiting thread too, as with `await`. A `NoCopy` result moves out, so either `await` or `outcome` gets it, once. The panic of a thread that was started with `s.spawn` still panics where the scope joins, also after `outcome` returned it. Start the thread with `spawn` when its panic should end there.

### Waiting for the first future.
`Future.wait_any` waits for the first of several futures and returns its index in the list. When several are done, it returns the index of the one that comes first in the list. The future at that index does not wait when it is awaited:
```cy
futs := []Future[str]{tool_async('a'), tool_async('b'), tool_async('c')}
i := Future.wait_any(futs)
print(futs[i].await())
```
Futures of spawned threads are waited for inside the VM. When none of the futures belongs to a spawned thread, the program is suspended until the host completes one of them (see [Suspending an eval](#suspending-an-eval)). An empty list panics.

The futures of one call have the same type `T`.

### Waiting for all futures.
`Future.await_all` waits for every future of a list and returns their results in the same order, like JavaScript's `Promise.all`:
```cy
sizes := Future.await_all([]Future[int]{spawn count('a.txt'), spawn count('b.txt')})
```
The threads run together from their `spawn`, so this takes as long as the slowest of them.

A spawned thread that panicked makes `Future.await_all` panic, as its `await` does, and the futures after it are not waited for. The results are a slice, so a `NoCopy` result such as a `Map` is a compile error. `await` each of those futures instead.

### Waiting with a time limit.
`time.await_timeout(fut, d)` waits for a future up to the `time.Duration` `d`. It returns the result, or `error.TimedOut` (core's `TimeoutError`) when `d` passed first. So `!` passes the error on, and `!else` gives a value in its place:
```cy
use time

sum := time.await_timeout(spawn checksum(path), time.seconds(5)) !else |err|:
    eprint('%{path}: %{err}')
    return
```
When the function of the thread returns a result, its error and the time out come in one result, and a single `!` unwraps both. For a `Future[E!T]` the result is `(TimeoutError || E)!T`, and for an open `!T` it is `!T`. A `switch` on the error of a closed set handles both:
```cy
type FetchError error:
    case Missing

fn fetch(url str) -> FetchError!str:
    ...

page := time.await_timeout(spawn fetch(url), time.seconds(5)) !else |err|:
    switch err:
        case .TimedOut => print('slow')
        case .Missing  => print('gone')
    return
```
When the set of the function has `TimedOut` itself, or the function returns an open `!T`, you cannot tell from `error.TimedOut` whether it comes from the time limit or from the function itself. When the difference matters, map the function's own `TimedOut` to another name in the thread with `!else`.

The time limit does not stop the work: the spawned thread goes on, and the future can be awaited again. A thread that still runs when the program ends is stopped, like any spawned thread.

In a fiber, only the fiber waits. For a group of fibers, a [scope deadline](#scope-deadlines) cancels the fibers themselves.

While an `os.trap` catches signals, the wait does not wake for one. Wait in shorter steps and look at `trap.try_wait()` between them.

### Resolving futures.
A `FutureResolver` produces a `Future` and completes it later. `FutureResolver.new` takes the type of the value, `future` returns the `Future`, and `complete` sets the value:
```cy
r := FutureResolver.new(int)
f := r.future()

r.complete(234)
print(f.await())    --> 234
```
The resolver is not `Sendable`, so it completes a future for a fiber of the same thread. A host function can return such a future and complete it later (see [Suspending an eval](#suspending-an-eval)).

## Fibers.
A fiber is a cooperative execution context that belongs to a thread. It has its own stack and shares the thread's heap. A fiber waits and gives up control, but it carries no value. Use a [generator](#generators) to produce values.

### Creating fibers.
`fiber` in front of a call creates a `Fiber`. The arguments are evaluated at once and the function is called at the first `resume`:
```cy
fn two_steps(name str):
    print('%{name}: first')
    suspend
    print('%{name}: last')

f := fiber two_steps('a')
print(f.status())      --> FiberStatus.suspended

_ = f.resume()         --> a: first
_ = f.resume()         --> a: last
print(f.status())      --> FiberStatus.done
```

`fiber` takes the first call only: `fiber f(x).resume()` resumes the new fiber.

Each fiber starts with a stack of 512 bytes that grows on demand like the thread's stack. A spawned thread can create fibers of its own.

### `suspend` and `resume`.
`suspend` gives control back to the `resume` call that is running the fiber. It takes no value and it can be used at any call depth, in a function of any signature:
```cy
fn crunch(data ^ArrayStore[int]) -> int:
    sum := 0
    for data |x|:
        sum += x
        if sum % 4096 == 0:
            suspend
    return sum
```
Outside of a fiber, `suspend` does nothing.

`resume` returns `.suspended` when the fiber suspended and `.done` when its function returned. Resuming a fiber that is done returns `.done` again. `status` returns `.suspended`, `.running` or `.done`. A fiber that resumed another fiber is `.running` until the other one gives control back.

A generator can be consumed inside a fiber, and `suspend` in a generator body suspends the fiber that consumes the generator. The generator stays `.running` until that fiber is resumed.

### Sharing state.
Fibers interleave on the same heap. Share state with a `^T` reference:
```cy
fn worker(name str, log ^ArrayStore[str]):
    for 0..2 |i|:
        log << '%{name} %{i}'
        suspend

log := ^ArrayStore[str]{}
a := fiber worker('a', log)
b := fiber worker('b', log)
while a.status() != .done or b.status() != .done:
    _ = a.resume()
    _ = b.resume()
--> log: a 0, b 0, a 1, b 1
```

A fiber of a [`scope` block](#scope-block) can borrow a value instead (see [Scope borrows](#scope-borrows)).

### `fiber` blocks.
`fiber:` takes a body instead of a call. The body is a [closure](#closures). When the fiber is made, it copies the locals that the body uses, and shares the ones that are declared with a reference type:
```cy
log := ^ArrayStore[str]{}
t := fiber:
    log << 'step 1'
    suspend
    log << 'step 2'

_ = t.resume()         -- log: step 1
_ = t.resume()         -- log: step 1, step 2
```

### Fiber entry rules.
The rules of a fiber entry are checked at the `fiber` expression:
```cy
generator fn countdown(n int) -> int:
    yield n
f := fiber countdown(3)    --> CompileError: A generator cannot be the entry of a fiber.

fn one() -> int:
    return 1
f := fiber one()           --> CompileError: The entry function of a fiber must return `void`.

fn bump(n &int):
    n.* += 1
n := 1
f := fiber bump(&n)        --> CompileError: Cannot borrow a stack value across fibers. The parameter type is `&int`. Use `^T`.

suspend 1                  --> ParseError: `suspend` takes no value. Use `yield` in a generator.
```
The arguments are owned by the fiber until its first `resume` passes them to the call. A `NoCopy` value moves into the fiber: `fiber serve(move conn)`, or `s.start(serve, {move conn})` in a [scope](#scope-block). It is destructed when the function returns, or when the fiber is cancelled or destructed.

A method is a fiber entry through its type, with the receiver as the first argument. A method call on a value is not an entry:
```cy
type Job:
    n int

fn (^Job) work(by int):
    self.n += by
    suspend
    self.n += by

job := ^Job{n: 0}
f := fiber Job.work(job, 2)
_ = f.resume()
print(job.n)               --> 2
g := fiber job.work(2)     --> CompileError: The entry of a fiber cannot be a method call on a value. Pass the receiver as the first argument: `fiber T.work(obj)`.
```
The receiver follows the rules of a parameter, so a method with a `&T` receiver cannot be a fiber entry.

### `await` in a fiber.
`Future.await()` inside a fiber does not block. When the future is not done, the fiber is suspended and `resume` returns `.suspended`, so the other fibers can run. `Future.wait_any` inside a fiber behaves the same way.

`resume` does not enter a fiber that waits: it returns `.suspended` at once until the future is done. `waiting` tells such a fiber apart from one that stopped at `suspend`:
```cy
fn waiter(fut Future[int], out ^int):
    out.* = fut.await()

r := FutureResolver.new(int)
out := ^0
w := fiber waiter(r.future(), out)
print(w.resume())     --> FiberStatus.suspended
print(w.waiting())    --> true
r.complete(7)
print(w.waiting())    --> false
print(w.resume())     --> FiberStatus.done
print(out.*)          --> 7
```

In the root context, outside of any fiber, `await` waits as before.

### Sleeping in a fiber.
`time.sleep(d)` inside a fiber suspends only the fiber. The other fibers of the thread run, and the fiber goes on after `d`:
```cy
fn nap(ms int, log ^ArrayStore[str]) -> !void:
    time.sleep(time.millis(ms))
    log << '%{ms}'

log := ^ArrayStore[str]{}
scope |s|:
    s.start(nap, {30, log})
    s.start(nap, {10, log})
    s.start(nap, {20, log})
-- The block took about 30 ms. The log is 10, 20, 30.
```
The fibers of one `scope` wake in the order of their times. That order does not hold between a `scope` and a `scope` inside one of its fibers. Once the inner scope runs, it runs every fiber of its own that is due before the outer scope goes on. So an inner fiber with a later time can run before an outer fiber with an earlier time, when both are due by then.

A fiber that is [cancelled](#cancellation) while it sleeps ends there. Outside a fiber, `time.sleep` pauses the thread.

`time.after(d)` returns a `Future[void]` that the thread completes after `d`: `time.sleep` in a fiber is `time.after(d).await()`. A timer future works where any future does. `Future.wait_any` of timers returns the first that is due. In the root context, the `await` of a timer sleeps until the timer is due. A timer that is dropped before it is due is forgotten.

When every fiber of the thread waits for a timer, the wait sleeps until the next one instead of asking the host (see [suspending an eval](#suspending-an-eval) for a wait on both). In a spawned thread, the wait sleeps until the next timer even when some fibers wait for other futures, because a fiber that wakes can complete them. A loop that resumes fibers itself sees the timers at `resume` and `waiting`.

### Sockets in a fiber.
A fiber that waits on a socket of `net` (`accept`, `read`, `write`, `recv_from`, `connect`) suspends only itself, like `time.sleep`. The thread polls the sockets of its fibers and resumes those whose socket is ready, so one thread serves many connections:
```cy
use net

-- Echoes what a client sends until it closes, then takes the next client.
fn worker(l &net.Listener) -> !void:
    buf := [512]byte(0)
    while:
        conn := l.accept()!
        while:
            n := conn.read(buf[..])!
            if n == 0:
                break
            conn.write(buf[0..n])!

-- `fibers` clients at a time, on one thread.
fn serve(l &net.Listener, fibers int) -> !void:
    scope |s|:
        for 0..fibers |i|:
            s.start(worker, {l})
```
To start a fiber for each connection as it comes, give the fiber that accepts a [`Scope`](#scope-type) of its own. The fibers of a `scope` block run after its body, so the body cannot wait for the clients:
```cy
fn accept_all(l ^net.Listener, s ^Scope) -> !void:
    while:
        conn := l.accept()!
        s.start(echo, {move conn})

fn echo(conn net.Conn) -> !void:
    conn.write(conn.read_all()!.span())!

l := ^net.listen('127.0.0.1', 8080)!
s := ^Scope.new()
s.start(accept_all, {l, s})
s.join()!
```
An error that `echo` returns ends the scope with all of its connections. A server handles the error in the function of the connection instead.

The time limit of `set_timeout` works in a fiber too. A fiber that is [cancelled](#cancellation) while it waits ends there. A socket that another fiber closes ends the wait with an error.

A fiber that computes without waiting does not keep the others from their sockets: the thread looks at the sockets at least every millisecond while it has fibers to run.

### Other waits in a fiber.
A call that cannot be polled runs on a thread of the worker pool while the fiber that made it waits for it, as `(spawn f()).await()` would. The worker pool runs up to 256 of these calls at once besides the threads for the CPU. These calls run this way:
* the requests of `http`
* the commands of `os` that run to their end (`run`, `read`, `run_status`)
* the names that `net` looks up (`net.connect('example.com', 80)`)

A fiber that is cancelled while such a call runs does not stop it. A request or a command goes on until it ends or its time limit passes, so give it a time limit (`timeout`). In the `@deinit` of a value of a cancelled fiber, the calls wait with the thread, so a cleanup that runs a command runs it to its end.

On macOS and Linux, a read of stdin (`os.read_line`, `os.input`, `os.read_stdin`, the stdin `File`) waits for input without the thread. `Trap.wait` looks for a signal every 20 ms while the other fibers run.

These still wait with the thread in a fiber:
* the methods of a running `os.Process` (`read_line`, `wait`)
* the files of `os` and `io`
* `os.read_password`
* stdin on Windows
* the functions of C

For a long one, `spawn` it and `await` the future in the fiber.

### Waiting for fibers.
A loop that resumes fibers calls `Fiber.wait_ready()` when every fiber waits. The call blocks the root context until a future that a suspended fiber awaits is done, and returns `true`. It returns `false` at once when no fiber awaits a future:
```cy
fn fetch(name str, n int, log ^ArrayStore[str]):
    res := spawn compute(n).await()
    log << '%{name}: %{res}'

log := ^ArrayStore[str]{}
a := fiber fetch('a', 2000000, log)
b := fiber fetch('b', 10, log)
while a.status() != .done or b.status() != .done:
    _ = a.resume()
    _ = b.resume()
    if a.waiting() and b.waiting():
        _ = Fiber.wait_ready()
```
Both computations are started before either result is taken.

A loop that resumes fibers needs `Fiber.wait_ready()`. Without it, the loop spins while the fibers wait, and it does not end when nothing else completes the futures. That is the case on a machine without spare worker threads, where the waiting root context runs the spawned tasks itself. It is also the case for futures that only the host can complete. For those, `Fiber.wait_ready()` suspends the program and the host sees the futures of all fibers (see [Suspending an eval](#suspending-an-eval)).

Called inside a fiber, `Fiber.wait_ready()` suspends that fiber until a future is done that one of its own fibers awaits. Its own fibers are the ones that it was the last to resume or to ask `waiting()` about, and the fibers of those. A future of a fiber that another fiber runs does not end the wait. The call returns `false` at once when none of its own fibers awaits a future.

A [`scope` block](#scope-block) does this loop itself.

### Fiber panics.
When a fiber panics, the thread panics and all of its fibers are terminated. The stack trace continues at the `resume` call of each fiber down to the main block.

A fiber cannot resume itself or a fiber that is waiting for it:
```cy
--> panic: The fiber is already running.
```

## Structured concurrency.
Structured concurrency ties the lifetime of a group of fibers and threads to a block of code. They are started in the block, and the block is not left before all of them are done. A failure of one fiber ends the others, and the error leaves the block like any other error.

### `scope` block.
A `scope` block runs a group of fibers and does the loop of [waiting for fibers](#waiting-for-fibers) itself. The name between the bars is a `Scope` that lives for the block. `start` adds a fiber: the arguments are evaluated at once, and the fibers run when the body is done:
```cy
fn fetch(name str, n int, log ^ArrayStore[str]) -> !void:
    res := spawn compute(n).await()
    if res < 0:
        return error.Negative
    log << '%{name}: %{res}'

fn fetch_all(log ^ArrayStore[str]) -> !void:
    scope |s|:
        s.start(fetch, {'a', 2000000, log})
        s.start(fetch, {'b', 10, log})
    -- Both fibers are done here.
    log << 'done'
```
A fiber that stops at `suspend` gives the others a turn. A fiber that awaits a future runs again once the future is completed. When every fiber waits for a future, the block waits like `Fiber.wait_ready()`.

The fibers of a scope do not outlive the block:

* When the body reaches its end, the block waits until every fiber is done.
* `return`, `break` and `continue` leave the block after the fibers are done. The result of `return expr` is evaluated after that, so it sees what the fibers did.

Blocks can be nested, and a fiber of a scope can have a `scope` block of its own.

### Scope errors.
The entry function of a fiber returns `void`, `!void` or `E!void`. An error ends the whole group:

* When a fiber returns an error, the other fibers are [cancelled](#cancellation) and the error leaves the block like a failing `!`: the function returns it, or it goes to the `else` block of an enclosing `try`, or it panics at the top level. The fibers that come after it in the same round are cancelled at once.
* When a `!` in the body fails, the fibers that were started are cancelled and the error goes on the same way.
* When a fiber returns an error while the block is left with `return`, `break` or `continue`, the error leaves the block instead of the statement.
* A fiber that cannot be cancelled runs to its end instead.

```cy
fn slow(log ^ArrayStore[str]) -> !void:
    log << 'slow: start'
    suspend
    suspend
    log << 'slow: end'

fn fail() -> !void:
    suspend
    return error.Failed

fn run(log ^ArrayStore[str]) -> !void:
    scope |s|:
        s.start(slow, {log})
        s.start(fail, {})

log := ^ArrayStore[str]{}
try:
    run(log)!
else |err|:
    print(err)         --> error.Failed
-- log: slow: start
```

Since an error leaves the block like a failing `!`, a `scope` block in a function needs a `!T` or `error` return type, or an enclosing `try` block:
```cy
fn run() -> int:
    scope |s|:             --> CompileError: A `scope` block needs a function that returns `!T` or `error`, or an enclosing `try` block. An error of its fibers leaves the block like a failing `!`.
        s.start(work, {})
    return 1
```

The error of the block has the error sets of the fibers that `start` on its name starts. A `void` fiber adds nothing, and an open `!void` fiber makes it any `error`. So a function with a closed error set can hold the block, and a fiber with a name outside the set is an error at its `start`:
```cy
type A error:
    case X

fn work() -> A!void:
    return error.X

fn run() -> A!void:
    scope |s|:
        s.start(work, {})
```
When the body uses the name in another way than `s.start(...)`, `s.spawn(...)`, `s.active()`, `s.timeout(d)` and `s.cancel_after(d)`, the error is any `error`, because other code could start any fiber. Examples of such a use are passing `&s` or `&&s` to a function and calling `s.join()`.

### Scope borrows.
Because the fibers are done when the block is left, `start` on the name of the block takes borrows. A fiber can read and write a value of the function that holds the block without a `^T` reference:
```cy
fn add(out &int, n int):
    suspend
    out.* += n

fn sum() -> !int:
    total := 0
    scope |s|:
        s.start(add, {&total, 1})
        s.start(add, {&total, 2})
    return total           -- 3
```
The rules follow from the lifetime of the fibers:

* The borrowed value is declared before the block. A value that is declared in the body is gone before the fibers are done: 'A fiber of the `scope` block cannot borrow `inner`, which is declared inside the block and is gone before the fibers are done. Declare it before the block.'
* The borrow lasts until the end of the block, like a borrow that a local of the block holds. While a fiber holds `&a`, the body cannot resize `a`. An exclusive borrow `&&a` is given to one fiber only.
* A fiber borrows a value itself or a field of it, not a place in the elements of a list or behind a reference. A copy of a list shares its elements (`ys := xs`), so another fiber or the body could free an element through the copy, and no check covers the fibers while they run: 'A fiber of the `scope` block cannot borrow `ys[1]`: the place is in the elements of a list or behind a reference, ...'. Give the fiber the list and an index:
```cy
fn show(rows &[][]int, k int):
    suspend
    print(rows.*[k][0])

fn run() -> !void:
    rows := [][]int{{1, 2}, {3, 4}}
    scope |s|:
        s.start(show, {&rows, 1})      -- not {&rows[1]}
```
* The arguments are written as a literal at the call: `s.start(func, {&a, 1})`.
* Only the name of a `scope` block takes borrows. `start` on any other `Scope`, including a `&Scope` that is passed to a function, and `fiber f(&a)` are compile errors: 'Cannot borrow a stack value across fibers. ...'

### Scope deadlines.
`s.timeout(d)` gives the fibers of a scope a deadline. When they are not done after `d` (a `time.Duration`), they are [cancelled](#cancellation) where they wait, and the scope fails with `error.TimedOut`:
```cy
use time

fn fetch(name str, ms int, log ^ArrayStore[str]) -> !void:
    time.sleep(time.millis(ms))      -- stands for a request
    log << name

log := ^ArrayStore[str]{}
try:
    scope |s|:
        s.timeout(time.millis(100))
        s.start(fetch, {'a', 20, log})
        s.start(fetch, {'b', 5000, log})
else |err|:
    print(err)                       --> error.TimedOut
print(log.len())                     --> 1
```
The error is `TimeoutError.TimedOut`, and the block adds the set `TimeoutError` to its error type. So a function with a closed set needs it: `fn fetch_all() -> (http.Error || TimeoutError)!void`. A fiber that failed before the deadline keeps its own error.

`s.cancel_after(d)` cancels the same way and ends the scope without an error. It stops the fibers that do not stop by themselves, such as a [`retry.repeat`](#retrying-and-repeating) loop:
```cy
use retry
use time

fn poll(log ^ArrayStore[str]) -> !void:
    retry.repeat(retry.spaced(time.seconds(1)), |_|)!:
        log << 'checked'

log := ^ArrayStore[str]{}
scope |s|:
    s.cancel_after(time.seconds(10))
    s.start(poll, {log})
-- About ten checks, and the block goes on.
```

The time counts from the call, and a later `timeout` or `cancel_after` replaces the deadline. A deadline that comes when no fiber or thread is left fails nothing, even when a fiber ran past it and returned. On a `Scope` that is used after a `join`, a deadline that is not due yet still covers the fibers of the next `join`.

The deadline covers the fibers and the [threads](#threads-in-a-scope) of the scope with all they wait for: their `await`, their `time.sleep`, a nested scope and its fibers and threads. A fiber or a thread is cancelled only where it waits. One that computes without a `suspend` runs until it suspends or returns. A call that blocks the thread (blocking I/O outside a fiber's `await`) ends before the cancel.

The deadline of a scope bounds the whole group. The limit for each try of a request is the request's own `timeout` option, and `retry`'s `up_to` bounds the retries.

### Threads in a scope.
`s.spawn(func, {args})` starts a thread of the scope and returns its `Future`, like `spawn func(args...)`. The arguments are evaluated and sent at the call, and the thread starts at once. It runs with the body, while the fibers of `s.start` run only when the block joins them. The block does not end before the thread does:
```cy
use os

fn save(path str, text str) -> !void:
    os.write_file(path, text)!

fn backup(paths []str) -> !void:
    scope |s|:
        for paths |path|:
            -- The future is dropped. The block still waits for the thread.
            _ = s.spawn(save, {path + '.bak', 'saved'})
    -- Every file is written here.
```
The thread belongs to the block on every way out:

* The block waits until each thread of `s.spawn` ended: at the end of the body, at `return`, `break` and `continue`, at a failing `!` and after a deadline. A dropped future does not let a thread out: `_ = s.spawn(log, {msg})` is joined too.
* When the block leaves with an error, or a deadline is due, the scope cancels its threads like its fibers. A thread stops where it waits, at an `await`, a `time.sleep`, a `suspend` or a nested `scope`, and the block waits until it ended.
* An entry function that returns `E!T` fails the scope like a fiber: the fibers are cancelled, and the error leaves the block like a failing `!`. The block adds `E` to its error type. `await` of the future gives the same `E!T`. The first error that the scope sees, of a fiber or of a thread, is the one that leaves.
* A panic of the thread panics where the block joins it, with 'Spawned thread panicked: ...'. An `await` that comes first panics there instead.
* The join does not take the result: it stays for `await`, even after the block. A result that cannot be copied (`NoCopy`) still moves out at the first `await`.
* A deadline covers the threads. `s.timeout(d)` cancels a thread that is not done when the deadline is due, and fails the scope with `error.TimedOut` after the thread ended. `s.cancel_after(d)` cancels it and ends the scope without an error.

When a thread is cancelled, its values are destructed with their `@deinit` on the way, and the code after the wait does not run. What the cancel does depends on what the thread is doing:

* A thread that computes without waiting runs to its end first, so a long computation delays the error by as much.
* A call that blocks the thread (a command of `os`, a request of `http`, the functions of C) delays the error in the same way. Such a call runs on the thread itself when the entry function makes it.
* A fiber that the thread starts hands a command or a request to the pool like any fiber. That call goes on after a cancel until it ends or its time limit passes.
* A thread that returned before the cancel keeps its result.
* A thread that the pool had not started yet does not run its entry at all.

A thread that was cancelled has no result, and `await` of its future panics with 'The spawned thread was cancelled.'. When a scope can cancel its threads (a deadline, an error that a `try` catches), take the results inside the block.

A thread can open a scope of its own. So work that splits itself (a tree of directories, divide and conquer) is a function that spawns itself, and each block adds up its parts after they ended:
```cy
use os

fn bytes_under(path str) -> !int:
    total := 0
    dirs := []str{}
    for os.read_dir(path)! |e|:
        p := path + '/' + e.name
        if e.kind == .directory:
            dirs += p
        else e.kind == .file:
            total += os.link_info(p)!.size
    scope |s|:
        parts := []Future[!int]{}
        for dirs |p|:
            parts += s.spawn(bytes_under, {p})
        for parts |part|:
            total += part.await()!
    return total
```
A cancel of the outer scope reaches every level where a thread waits, even while a thread between computes. A thread that walks without waiting runs to its end first.

Every directory below `path` is a thread here, so a large tree holds many threads at once, each with its own heap. Stop splitting below a few levels and walk the rest in the thread, like the `-split` of `examples/tree_size.cy`.

The deadline covers the threads and the fibers of the scope, not the code of the block. An `await` in the body of a block on the main thread waits past it. Under a deadline, let the scope wait and take the result after it, with a `Scope` value:
```cy
fn measure(root str) -> !int:
    s := Scope.new()
    s.timeout(time.seconds(30))
    whole := s.spawn(bytes_under, {root})
    s.join()!                  -- `error.TimedOut` after every thread ended
    return whole.await()!
```
Inside a thread, the body of a nested block runs in a fiber. When the thread is cancelled, the `await` of that body is cancelled like the thread's other waits. The example `examples/tree_size.cy` puts both together.

A cancel covers the whole tree below the scope at once, like a cancel scope of Trio or the cancel of a parent job in Kotlin. The threads that a cancelled thread started are cancelled with it, where they wait. They do not wait for the thread between to pass the cancel on.

A cancelled thread also stops at the end of a block whose threads were cancelled, even though nothing waited there. The code after the block would otherwise go on with results that lack the work of those threads.

So a `@deinit` that runs during the cancel cannot `await` the threads that the thread started before ('The spawned thread was cancelled.'). A thread that the `@deinit` starts then is not cancelled, and can do the cleanup:
```cy
fn (&Log) @deinit():
    s := Scope.new()
    _ = s.spawn(flush, {self.path})   -- runs to its end, also during a cancel
    s.join() !else |err|:
        eprint('flush: %{err}')
```

The arguments follow the rules of `spawn`. They are [`Sendable`](#sendable-values) values, and a borrow is the compile error 'Cannot borrow a value across threads. ...', even on the name of the block. A thread runs with the body, so it cannot read the function's locals the way a fiber does.

A `scope` block inside a thread waits the same way. A fiber that waits for the threads of its own nested block gives control back to the others meanwhile. On a target without threads (wasm32), `s.spawn` is not available, like `spawn`.

### `Scope` type.
The block is built on the `Scope` type, which can be used directly when the group does not fit a block:

* `Scope.new()` returns an empty scope.
* `start(func, {args})` adds a fiber whose function returns `void`, `!void` or `E!void`. It does not take borrows. A `NoCopy` argument moves in: `s.start(f, {move x})`.
* `spawn(func, {args}) -> Future[T]` starts a [thread of the scope](#threads-in-a-scope).
* `join() -> !void` runs the fibers until all are done and waits for the threads. It returns the first error after cancelling the fibers.
* `abort()` cancels the fibers that are not done and the threads, and waits for the threads.
* `active()` returns the number of fibers that are not done and threads that did not end.
* `timeout(d)` and `cancel_after(d)` set a [deadline](#scope-deadlines). Once that deadline is due, the scope has none.

```cy
fn work(n int, log ^ArrayStore[int]) -> !void:
    suspend
    if n == 2:
        return error.Two
    log << n

log := ^ArrayStore[int]{}
s := Scope.new()
s.start(work, {1, log})
s.start(work, {2, log})
s.start(work, {3, log})
print(s.active())      --> 3
try:
    s.join()!
else |err|:
    print(err)         --> error.Two
print(s.active())      --> 0
print(log.len())       --> 1
```
A `Scope` value that is destructed joins its fibers and threads first, and an error that is left then panics. A fiber that calls `join` on the scope that is running it panics: `The scope is already running its fibers.`

## Cancellation.
Cancellation ends a fiber at the point where it is suspended. This is how a [scope](#scope-errors) ends the fibers that are left after a failure. A fiber that is dropped before it is done is cancelled too. A thread of a plain `spawn` is not cancelled: it runs to its end. A thread of a `scope` is cancelled where it waits (see [Threads in a scope](#threads-in-a-scope)). A generator is not cancelled but [ended](#ending-a-generator).

### `cancel`.
`cancel` ends a fiber that is not done, and the rest of its function does not run. Every call that the fiber is in returns at once, from the innermost one out, and the values that the calls own are destructed as at a `return`. No code of the fiber runs after the point where it was suspended, except the `@deinit` of those values:
```cy
type Conn:
    id int

fn (&Conn) @deinit():
    print('closed %{self.id}')

fn query(conn &Conn) -> int:
    suspend                -- Waiting for the reply.
    return 1

fn session(id int):
    conn := Conn{id: id}
    print('rows: %{query(&conn)}')

f := fiber session(7)
_ = f.resume()
print(f.cancel())          --> closed 7
                           --> true
print(f.status())          --> FiberStatus.done
```
`cancel` returns whether the fiber is done afterwards. A fiber that was never resumed is ended without the call, and its arguments are released. A fiber that is running is not cancelled: `cancel` returns `false` and the fiber stays as it is.

A fiber that is suspended inside a `@deinit` is cancelled too. The `@deinit` does not run further, like any other function that the fiber is in. The rest of the value is destructed: its fields, the other elements of the collection it is in, the object of the `^T` reference that held it, and the frame of a generator that was ended.

A fiber that is suspended inside the body of a generator is cancelled like any other: the body's values are destructed, the generator is done, and the function that consumes it returns.

A fiber that holds a `Scope`, or that waits in a `scope` block of its own, cancels the fibers of that scope when it is cancelled.

### Destructing a fiber.
A fiber that is destructed while it is in progress is cancelled first, and so is every fiber that its frames hold. The cancel runs the `@deinit` of the values. When a `@deinit` stops at a `suspend` or an `await`, it ends there, like the functions that the fiber was in. The cancel then goes on with the other values:
```cy
type Res:
    id int

fn (&Res) @deinit():
    print("deinit %{self.id}")
    suspend
    print('not reached while cancelled')

fn work():
    a := ^Res{id: 1}
    b := ^Res{id: 2}

fn start():
    f := fiber work()
    _ = f.resume()      -- Suspended in the `@deinit` of `b`.

start()                 -- The cancel ends that `@deinit` and releases `a`, whose `@deinit` stops too.
--> deinit 2
--> deinit 1
```
Code after a `suspend` or an `await` in a `@deinit` does not run when the fiber is cancelled. Cleanup that must happen belongs before that point.

A fiber that cannot be cancelled panics with 'The fiber is still in progress.' when it is destructed.

## Generators.
Generators are stackless coroutines that are intended to yield values incrementally. A function declared with `generator fn` returns a `Generator[Fn]` when invoked. The return type in the signature is the type of the yielded values:
```
generator fn iterate() -> int:
    yield 123
    yield 456

gen := iterate()
print(gen)
--> Generator[fn()->int]
```
`yield` pauses the current generator and returns a value back to the call site of `Generator.next`.

The type argument is the function type, not the type of the values. `Generator[int]` is the compile error '`Generator` takes a function type, such as `Generator[fn() -> int]`, but found `int`.' `Func` and `OpaqueFunc` report the same.

### Generator rules.
A generator outlives the call that created it, so its parameters, including a method's receiver, cannot be borrow types. Examples are `&T`, `[&]T`, `?&T` and a struct that holds a borrow. Pass a value or a `^T` pointer instead:
```cy
generator fn watch(p &int) -> int:    --> CompileError: A `generator fn` cannot take the borrow type `&int` as a parameter.
    yield p.*

generator fn watch(p ^int) -> int:    -- OK
    yield p.*
```
A borrow of a variable of the generator cannot be used across a `yield`:
```cy
generator fn count(n int) -> int:
    x := n
    p := &x
    yield p.*       --> CompileError: `x` is borrowed across a `yield`.
    x = 100
    yield p.*
```
A generator keeps its variables while it waits at a `yield`, but they can be at another place of the stack when it continues.

A borrow that is not named after the `yield` statement is allowed (`p := &x` then `yield p.*` as its last use), and so is a new borrow after the `yield`. What a `^T` variable points to does not move, so a borrow into it can stay.

A generator cannot `yield` inside `for xs |x|:` when `xs` is a variable of the generator ('`xs` is borrowed by the `for` loop across a `yield`. ...'). A `for` loop borrows what it iterates until the loop ends. Loop over the indexes instead, which reads `xs` again after each `yield`:
```cy
generator fn evens(xs []int) -> int:
    for 0..xs.len() |i|:
        if xs[i] % 2 == 0:
            yield xs[i]
```

A method can be a generator. The receiver is kept by the generator like any other parameter, so it must be a `^T` pointer and not a borrow:
```cy
type Bag:
    n int

generator fn (^Bag) items() -> int:
    for 0..self.n |i|:
        yield i

b := ^Bag{n: 3}
for b.items() |v|:
    print(v)
```

A generator can be a function template. As with any function template, `[T]` parameters are expanded explicitly and `%T` parameters are inferred from the arguments:
```cy
generator fn rep[T Any](x T, n int) -> T:
    for 0..n |i|:
        yield x

generator fn rep2(x %T, n int) -> T:
    for 0..n |i|:
        yield x

for rep[int](1, 3) |v|:
    print(v)
for rep2('a', 3) |s|:
    print(s)
```

`generator` is not a reserved word. It is a modifier only when `fn` follows it, so it can still be used as a name. A hidden generator is written `-generator fn`, and attributes go before the modifier (`#[inline] generator fn`). `yield` outside a `generator fn` is a compile error.

The `#[generator]` attribute of earlier versions was removed. It is a parse error that names the replacement: 'The `#[generator]` attribute was replaced by `generator fn`.'

### Resuming a generator.
A generator begins and resumes execution with `next`, which returns the next yielded value as an optional:
```cy
while gen.next() |res|:
    print(res)
    --> 123
    --> 456
```

A generator can also be iterated with `for`, which resumes it until it is done:
```cy
for iterate() |res|:
    print(res)
    --> 123
    --> 456
```

The current state of a generator can be obtained with `Generator.status`:
```cy
gen := iterate()
print(gen.status())
--> GeneratorStatus.suspended

while gen.next() |res|:
    pass

print(gen.status())
--> GeneratorStatus.done
```

`next` returns `none` once when the function returns: at the end of its body or at a `return` without a value. After that the generator is `.done`, and another `next` panics: 'The generator is already done.'

A `return` with a value gives that value as the last one: `next` returns it, and the next `next` returns `none` and ends the generator. So `for` and `collect()` take the value of the `return` and stop after it:
```cy
generator fn countdown(n int) -> str:
    for 0..n |i|:
        yield str(n - i)
    return 'liftoff'

for countdown(2) |s|:
    print(s)    --> 2, 1, liftoff
```

### Taking the first values.
`take(n)` gives the next `n` values of a generator, or fewer if it ends before them. It does not run the generator. The values are made when the result is iterated, so a generator that never ends can be taken from:
```cy
generator fn naturals() -> int:
    i := 0
    while:
        yield i
        i += 1

for naturals().take(3) |n|:
    print(n)    --> 0, 1, 2
```
The result (a `GeneratorTake`) shares the generator. A generator in a variable goes on after the values that were taken. A generator that is only in the result is ended when the result is destructed:
```cy
gen := naturals()
for gen.take(2) |n|:
    print(n)            --> 0, 1
print(gen.next().?)     --> 2
```
After the last value, the result's `next` keeps returning `none`, even when the generator ended first. A negative `n` panics: `Expected a count of 0 or more, found -1.`

Slices and other collections have no `take`, `map`, `filter` or `reduce`. Write a `for` loop, or a slice range such as `xs[0..n]`.

### Collecting the values.
`collect()` resumes a generator until it ends and returns its values in a new slice. It does not return for a generator that never ends, so take the first values of one with `take(n).collect()`:
```cy
generator fn countdown(n int) -> int:
    for 0..n |i|:
        yield n - i

print(countdown(3).collect())          --> {3, 2, 1}
print(naturals().take(4).collect())    --> {0, 1, 2, 3}
```
A generator that already ended collects an empty slice, and the values that were taken from it before are not in the result.

### Ending a generator.
`end` ends a generator that is not done. The values of its body are destructed and the status becomes `.done`:
```cy
gen := iterate()
print(gen.next())      --> 123
gen.end()
print(gen.status())    --> GeneratorStatus.done
```
A generator that is destructed before it is done is ended the same way.

A generator cannot be reset to its entry point. Call the function again for a new generator.

## Planned concurrency features.

These are not planned. Use the way that is given:

* Future chains (`then_spawn`). A fiber that awaits the future and continues does the same on one thread.
* Shared memory between threads, and channels. Threads exchange values through the arguments and the result of `spawn`.
* An `await` that waits for futures of different types. `Future.wait_any` takes futures of one type.
* Thread status. A parent thread `await`s the result of a child thread, and a panic of the child reaches it there.
* SIMD vector types. The runtime uses SIMD internally (for example in `str.index`), but the language has no vector operations.


# Metaprogramming.

<table><tr>
<td valign="top">

* [Compile-time execution.](#compile-time-execution)
  * [Inline evaluation.](#inline-evaluation)
  * [Inline type creation.](#inline-type-creation)
  * [`#if` inline.](#if-inline)
  * [`#for` inline.](#for-inline)
  * [`#switch` inline.](#switch-inline)
  * [`switch #for` inline.](#switch-for-inline)
  * [Compile-time variables.](#compile-time-variables)
* [Conditional compilation.](#conditional-compilation)
* [Runtime execution.](#runtime-execution)
</td><td valign="top">

* [`meta` module](#meta-module)
* [Reflection.](#reflection)
* [`#[bind]` hooks.](#bind-hooks)
* [Templates.](#templates)
* [Generic types.](#generic-types)
* [Compile-time types.](#compile-time-types)
  * [`type` type.](#type-type)
  * [`fnsym` type.](#fnsym-type)
  * [`EvalStr` type.](#evalstr-type)
  * [`EvalInt` type.](#evalint-type)
* [Attributes.](#attributes)
</td>
</tr></table>

[^top](#table-of-contents)

## Compile-time execution.
Compile-time execution runs code during the compilation of the user's program.

### Inline evaluation.
Inline evaluation is a form of compile-time execution where the code is evaluated as each node in the AST is visited. It cannot emulate the entire language, but it can evaluate many basic operations. Eligible types can be materialized into IR for code generation.

A `const` declaration evaluates its initializer at compile-time, including the recursive calls to the `fib` function:
```cy
fn fib(n int) -> int:
    if n < 2:
        return n
    return fib(n - 1) + fib(n - 2)

const fib25 = fib(25)
```

The calls that a compile-time evaluation makes can be nested at most 100 deep, and fewer when their bodies are large expressions, because each call runs on the compiler's own stack. `fib(25)` recurses 25 calls deep and is fine. A recursion that goes past the limit is the compile error 'The calls at compile time are nested too deeply. The limit is 100 calls, and fewer when the bodies are large.' Write a deep recursion as a loop. The limit of template expansions does not count these calls.

Compile-time evaluation also has a step limit, as the VM has fuel. One compile can take at most 1000000 loop iterations and calls at compile time, counted across its modules (`#for` iterations included). `fib(25)` makes about 240000 calls and is fine. `fib(30)` makes 2.7 million and is the compile error 'Compile-time evaluation takes too many steps. A compile can take at most 1000000 loop iterations and calls at compile time. Move the work to run time.' Without the limit, a `for` with a large end would hold the compiler without end. A `return` inside a `for` ends the loop, so the iterations after it are not counted.

Matching an overloaded call analyzes its arguments for each candidate. Only the analysis that is kept counts toward the step limit, but all the analyses together, those discarded included, may take at most 4000000 steps. At each level of overloaded calls, an argument is analyzed about once more than the number of candidates that are tried. The steps that a compile-time call can take in such an argument are therefore fewer.

Two examples go over this second limit: `foo(spin(500000))` with four candidates of `foo` and none that matches exactly, and `foo(foo(spin(300000)))` with three candidates. Both are the compile error 'Compile-time evaluation takes too many steps. Matching overloaded calls analyzes their arguments again for each candidate, and a compile can take at most 4000000 steps counting those. Move the work to run time, or call it outside the overloaded calls.' Assign the result of the compile-time call to a `const` first.

Compile-time values have a memory limit, as the VM has one:
* The values that compile-time evaluation holds at once can take at most 256 MiB in one compile. Doubling a string at compile time 31 times (`s = s + s`) is the compile error 'Compile-time evaluation uses too much memory. A compile can hold at most 256 MiB of compile-time values at once. Move the work to run time.' at the expression that went over.
* All that compile-time evaluation allocates, values freed again included, can take at most 4 GiB. Building a 64 MiB string a hundred times is 'Compile-time evaluation allocates too much memory. A compile can allocate at most 4096 MiB at compile time, counting the values freed again. Move the work to run time.'

A string literal can have at most 64 KiB anyway, and building one a byte at a time stays under the limits.

Template instances have their own limit: one compile can create at most 50000 instances of type and function templates. A template that expands itself with two new arguments each level (`f[N - 1, P * 2]() + f[N - 1, P * 2 + 1]()`) doubles its instances with each level. It reaches the limit at about 15 levels: 'Too many template instances. A compile can create at most 50000 instances of templates. Expand fewer distinct arguments, or move the work to run time.'

To evaluate an expression inline, wrap it with `#{}` if it is not already in a compile-time context:
```cy
-- Assign pre-computed value to a local.
res := #{fib(25)}
```

Inside a compile-time body, locals (`t := 0`), compound assignment (`t += 1`), `for` ranges, `if`, `switch` and fixed-size vectors (`v := [3]int(0)`, `v[i]`, `v[i] += 1`) evaluate the same as at runtime. A vector index out of range is a compile error.

The operators of the built-in number types give the same value as at runtime:
* A signed integer that overflows is the compile error 'Integer overflow.'
* A raw integer (`byte`, `r16`, ...) wraps at its width.
* `/` truncates. Integer `/` or `%` by zero is a compile error instead of the runtime panic.
* `>>` is a logical shift. A shift of the width or more gives `0`.
* A narrower integer widens to the type of the other operand.
* The operand of `-` and `~` widens to the expected type, also on the left of a larger expression: for an `int` parameter, `-g32() * 1000000000` of `fn g32() -> i32` is `-3000000000`.
* An integer and a float mix as they do at runtime: `const r = k * 2.5`, `const r = 2.5 * k` and `const t = k == 7.0` work for an integer constant `k`.

Locals and parameters are variables as at runtime. A parameter can be assigned (`x = x + 3`, `a[1] = n`). A method call works on either (`t.len()` for `t := s + s`). A `&self` or `&&self` method (`p.reset()`, `o.p.set(9)`, `a[0].set(9)`) changes the local or the parameter, including a field or an element of it.

A string at compile time has the methods of a string literal, `len()` and indexing, even as a `str` parameter (`s.len()`, `s[1]`). `str` methods written in Cyber, such as `'abc'.last()`, therefore work. A method that has no compile-time body, such as `s.upper()`, is the compile error '`str.upper` cannot run at compile time.' A local that holds a text literal (`s := 'abc'`) is a `str` once it is borrowed.

A borrow works as at runtime. `read(&n)` and `bump(&&p)` borrow the local, and `incr(&&o.n)` and `incr(&&a[1])` borrow a field or an element of it. `r := &p` sees a value that is assigned to `p` later. `id(&P{x: 3}).x` borrows a temporary that lives to the end of the statement. `&&K` of a constant `K` is the compile error 'Cannot exclusively borrow the constant `K`. ...', as at runtime.

A span literal for a `[&]T` or `[&const]T` parameter (`sum({1, 2, 3})`) borrows a temporary vector of its elements. A span literal in a local (`var xs [&]int = {1, 2}`) lives as long as the block. Indexing a span out of range is a compile error. So is indexing a span built from its fields (`{base: &n, length: 100}`), which could read past `n`. Assigning to a span element is not supported yet.

A `Ptr[T]` is not dereferenced at compile time (`p.*`, `p.* = v`), because its memory is the compiler's. A pointer made from an integer (`as[Ptr[int]] 4096`) or with pointer arithmetic would read or write anywhere in that memory. A dereference is therefore the compile error 'Cannot dereference `Ptr[int]` at compile time.', even as the receiver of a `&self` or `&&self` method. The `Ptr` that a compile-time builtin returns for an element, as `type.info(S)` does for the fields of `S`, can be read.

Operations that the evaluator does not support yet are compile errors. Most of them contain `Unsupported`, such as 'Inline eval: Unsupported ...' for a statement and 'Unsupported inline eval: ...' for an operator.

### Inline type creation.
Inline evaluation can create types. Currently, only structs can be created, with `meta.new_struct`:
```cy
type MyType[T Any] const: 
    struct_t := type.info(T).!struct
    fields := [struct_t.fields.len()]meta.StructField({name: '', type: void, offset: 0, state_offset: 0})
    for 0..struct_t.fields.len() |i|:
        field := struct_t.fields[i]
        fields[i] = {
            name: 'myfield' + str(i),
            type: field.type,
            offset: 0,
            state_offset: 0,
        }
    return meta.new_struct(fields, {})

type Foo:
    a int
    b str

v := MyType[Foo]{myfield0: 1, myfield1: 'x'}
print(v.myfield1)    --> x
```
A text literal is an `EvalStr` at compile-time and `str(i)` is a `str`. `+` joins the two into an `EvalStr`, which is a `str` where one is expected.

A type that the body creates (`meta.new_struct`) belongs to the declaration, so you can declare methods with its name. This lets you declare a flag set in one place, with fields that come from a list, and the methods read the same list:
```cy
use meta

const FlagNames = [_]str{'verbose', 'color', 'dry_run'}

type Flags const:
    fields := [FlagNames.len()]meta.StructField({name: '', type: void, offset: 0, state_offset: 0})
    for 0..FlagNames.len() |i|:
        fields[i] = {name: FlagNames[i], type: bool, offset: 0, state_offset: 0}
    return meta.new_struct(fields, {})

fn (&Flags) enabled() -> []str:
    names := []str{}
    #for 0..FlagNames.len() |i|:
        if meta.access(self, #{FlagNames[i]}):
            names.append(#{FlagNames[i]})
    return names

fn Flags::all_off() -> Flags:
    return {verbose: false, color: false, dry_run: false}

f := Flags{verbose: true, color: false, dry_run: true}
print(f.enabled())                     --> {'verbose', 'dry_run'}
print(Flags.all_off().enabled().len()) --> 0
```
Adding `'trace'` to `FlagNames` adds the field and its place in `enabled()`.

The methods move to the created type when the body has run. The body completes the type before that, so `@deinit`, `@copy`, `@clone` and `@send` cannot be declared for it yet ('`@deinit` cannot be declared for `Gen`: a type that a `const` body creates cannot have `@deinit`, `@copy`, `@clone` or `@send` yet.'). A method cannot be declared yet for a `type X[T] const:` template ('`m` cannot be declared for `X`: a method cannot be declared for a `type X[...] const:` template yet.').

The type is what the body returns, so the body cannot name the type that it creates. Using `type.info(S)` or a field of type `?^S` inside `type S const:` is the compile error 'The type `S` cannot be used before its `const` body returns it.' Declare a struct that refers to itself with `type S:`.

### `#if` inline.
The `#if` statement evaluates its condition expression inline and inserts its child statements if the condition evaluates to `true`:
```cy
fn report():
    #if meta.system() == .windows:
        print('Running on Windows.')
    #else:
        print('Running on %{meta.system()}')
```
See [Conditional compilation](#conditional-compilation) for what an `#if` can hold at the top level of a file.

### `#for` inline.
The `#for` statement iterates at compile-time and inserts its child statements on every iteration. The following function prints the name of every field in the type `Foo`:
```cy
fn field_names():
    #struct_t := type.info(Foo).!struct
    #for 0..struct_t.fields.len() |i|:
        #field := struct_t.fields[i]
        print(#{field.name})
```
The body of a `#for` at the top level of a file can hold compile-time statements only (see [`#switch` inline](#switch-inline)). A `#for` that inserts `print` calls therefore goes in a function.

### `#switch` inline.
The `#switch` statement evaluates at compile-time and inserts the child statements of the matching case block:
```cy
#switch type.info(T):
    #case .struct |struct_t|:
        print('a struct')
    #case .option |option_t|:
        print('an optional')
    #else:
        print('unsupported')
```

At the top level of a file, the case blocks of `#switch` and the body of `#for` can hold compile-time statements only. A statement that runs is a compile error there:
```cy
#switch meta.system():
    #case .macos:
        print('macos')    --> CompileError: Only compile-time statements are allowed here.
```

### `switch #for` inline.
A regular `switch` statement with a `#for` block can automatically expand all `case` statements:
```cy
switch value:
    #for meta.enum_values(MyEnum) |Tag|:
        case Tag:
            print('value is a %{Tag}')
```

### Compile-time variables.
Compile-time variables are declared with a leading `#`:
```cy
#info := type.info(Foo)
```
`#var x i32 = 1` declares the type like `var x i32 = 1`: the value must be an `i32`, and a literal takes that type. `#a, b := 1, a + 1` declares `a` and then `b`, the same as `#a := 1` and `#b := a + 1`.

A compile-time variable cannot be assigned after its declaration. `#a = 2` and `#a, b = b, a` are the compile error 'A compile-time variable cannot be assigned. Declare another one: `#b := ...`.'

## Conditional compilation.
Use [`#if`](#if-inline) with a condition that is known at compile-time to compile code conditionally. Only the branch that is taken is analyzed, so the other branch can use declarations that do not exist on the current target:
```cy
use meta

fn path_sep() -> str:
    #if meta.system() == .windows:
        return '\\'
    #else:
        return '/'
```

The `meta` module provides the conditions:

* `meta.system()` returns the target system (`.macos`, `.linux`, `.windows`, ...), `meta.cpu()` the CPU architecture, `meta.endian()` the byte order and `meta.pointer_width()` the width of a pointer in bits.
* `meta.is_vm_target()` tells whether the program is compiled for the VM. It is always `true`: the bytecode VM is the only backend.
* `meta.build_mode()` returns the build mode of the compiler, and `meta.build_flag(name)` and `meta.build_option(name)` read the options of the build.

At the top level of a file, an `#if` can only hold compile-time statements such as `#c.bind_lib(...)` or a compile-time variable. A statement that runs is a compile error: 'Only compile-time statements are allowed here.' A declaration (`fn`, `type`, `use`) cannot be placed in an `#if`. Declare one function and select inside its body, as in the example above.

## Runtime execution.
The `cy` module provides an API to [libcyber](#libcyber).

`cy.eval` evaluates source code in an isolated VM:
```cy
use cy

res := cy.eval('''
fn main() -> int:
    return 1 + 2
''')!
print(res)
--> 3
```

Isolated means that the new VM prints where this VM prints and has none of its other settings. It imports the modules of the library (`core`, `meta`, `math`, `cy`, `c`, `io`, `test`, `time`, `json`, `peg`, `regex`, `toon`, `path`, `random`, `retry`, `encoding`, `url`, `csv`, `toml`, `binary`, `compress`). It imports nothing that the host's loader adds: not `os`, not a file. `hash`, `glob` and `term` use `os`, so it cannot import them either. `cy.VM()` creates such a VM for more than one eval, and `cy.repl(read_line)` runs a REPL session in one.

Whoever makes a VM decides what it can import. The CLI has `cli.new_vm()`, a VM that imports what a script run by `cyber` imports. `cy.REPL.new(vm)` runs a REPL session in a VM that the caller made:
```cy
use cli
use cy

vm := cli.new_vm()
res := vm.eval('eval', "use os\nos.cwd()!", {persist_main: true})
print(vm.value_desc(res.val_t, res.value))
--> `str` '/home/user/project'
```
A host that embeds the library gives its own modules to a session the same way. A function that the host binds sets the resolver and the loader of the new VM (`VM.inner` is the `CLVM*`) before the VM goes to `cy.REPL.new(vm)`.

## `meta` module.
The `meta` module contains metaprogramming utilities. See the [`meta` docs](api.html#meta).

`meta.load(path)` reads a file at compile time and gives its contents as a string constant:
```cy
use meta

const banner = meta.load('banner.txt')
print(banner)
```
The path is relative to the directory of the main source, even in an imported module, and the file must be under that directory. An absolute path, a `..` that climbs out of the directory or a symbolic link that points out of it is the compile error '`meta.load` reads files under the directory of the main source. `/etc/hosts` leaves it. Copy the file next to the script, or pass its contents to the script.'

`meta.log(x)` prints `x` to stderr while the code compiles. It runs only at compile time: in a function body, write it as a `#` statement (`#meta.log(n)`). A plain `meta.log(n)` there is the compile error '`meta.log` runs only at compile time. Write `#meta.log(...)` to run it when the code compiles.' The argument must be known at compile time, so a local of the function cannot be logged this way. The other compile-time functions that take any type (`meta.enum_case`, `meta.enum_values`) are the same, with a hint to compute the value in `#{...}`.

A file that cannot be read is the compile error '`meta.load` cannot read `x.txt`: FileNotFound.' (a directory: '... `sub`: IsDir.'). A source that has no directory (an eval with the uri `main`, stdin) cannot load files. A host that sets `deny_ffi` keeps a script from using `meta.load` (see [Denying C FFI](#denying-c-ffi)).

## Reflection.
`type.info` returns compile-time type info. See [`TypeInfo` docs](api.html#meta):
```cy
#info := type.info(Foo).!struct
#meta.log(info.fields.len())
```

`type.of(e)` is the type of the expression `e`. The expression is only checked, never evaluated. `type.of(if (c) make() else other())` calls neither function, and a `move` inside it is a compile error.

A trait has the case `.trait` with its name:
```cy
type Shape trait:
    fn area() -> float

fn kind(%T type) -> str:
    #switch type.info(T):
        #case .trait |trait_t|:
            return 'trait ' + #{trait_t.name}
        #else:
            return 'other'

print(kind(Shape))    --> trait Shape
```

Runtime type info is currently limited to a name and ID:
```cy
rt_type := MetaType(Foo)
print(rt_type.id())
--> 123

print(rt_type.name())
--> Foo
```

## `#[bind]` hooks.
The `#[bind]` annotation creates a compiler hook for a type or function declaration.
[`libcyber`](#libcyber) allows an embedder to register these hooks.
Many of the builtins in Cyber core and std modules are implemented using these bind hooks.

A bound function can return a closed [error set](#error-set-type) (`#[bind] fn get() -> Error!int`, or a value `-> Error`). A direct call checks the name that the host gives. A name outside the set panics at the call with 'Native function `mod.get` returned `error.Foo`, which is not in `mod.Error`.'

A call through a function value, a function union or a trait does not know its callee, so it checks by the return type of its signature: 'A native function called through a function value or a trait returned `error.Foo`, which is not in `mod.Error`.' A script function always keeps to its set, so for one the check never fails.

Only a return type that is the set itself or a result with it (`E`, `E!T`) is checked. The following are not checked, and the host must still give only names of the set:
* a set inside another type (`?E`, a field, `[]E`)
* a call whose result is discarded
* a compile-time call

## Templates.
Templates generate varying types and functions with template parameters.
See [Custom types / Type templates](#type-templates) and [Functions / Function templates](#function-templates).

> _Background._ A template is expanded into a separate copy of the code for each set of arguments, and its body is checked when it is expanded, as in C++ and Zig. Rust and Swift check a generic body once against its constraints. The cost is that an error in a template that is never expanded goes unnoticed.

## Generic types.
Generic types are type constraints for parametric polymorphism. A generic type is not a concrete type itself, but a placeholder that constrains an input type. Generic types constrain template parameters (`[T Any]`, `[T Shape]`), and a trait can also be the type of a function parameter.

The `Any` type is a generic type that has no constraints, allowing any `type`:
```cy
type MyContainer[T Any]:
    inner T
```

A trait is considered a generic type. It constrains a type to those that implement its interface:
```cy
type Shape trait:
    fn area() -> float

fn less(a Shape, b Shape) -> bool:
    return a.area() < b.area()
```
When a function parameter contains a trait type, the function becomes generic. The function is then specialized by the call site arguments.

`Any` only constrains a template parameter. No value has the type `Any`, so a parameter, a return type, a variable or a field of it is a compile error. For example, `fn show(x Any)` is '`Any` is not the type of a value. It cannot be the type of a parameter. It only constrains a template parameter, such as `[T Any]`. A function parameter of any type is written `x %T`.' Use an inferred parameter instead, `fn show(x %T)`. See [Function templates](#function-templates).

A trait and `Dyn[Shape]` have no size of their own either. A trait can be the type of a parameter of a named function, which makes the function generic. It cannot be the type of a lambda parameter or of a variable, a return type, or a part of a function type. `Dyn[Shape]` is always used behind a reference or a borrow:
```cy
fn grow(s Dyn[Shape]) -> int:       --> CompileError: The type `Dyn[Shape]` has no size. It cannot be the type of a parameter. Use a reference `^Dyn[Shape]` or a borrow `&Dyn[Shape]`.
fn pick(n int) -> Shape:            --> CompileError: The trait `Shape` is not the type of a value. It cannot be a return type. Use a reference `^Dyn[Shape]` or a borrow `&Dyn[Shape]`.
fn total(s &Dyn[Shape]) -> float:   -- any shape, dispatched at run time
```

`Any`, a trait and `Dyn[Shape]` cannot be a type argument of a container either. A reference, a borrow or a pointer to `Any` or to a trait has no value. In a trait, `Self` is the trait, so a method that takes another value of it is declared with `&Dyn[Shape]`, not `&Self`. A list of different shapes holds references to them:
```cy
fn show(m Map[str, Any]):           --> CompileError: `Any` is not the type of a value. It cannot be held by `Map[str, Any]`. It only constrains a template parameter, such as `[T Any]`.
fn sum(xs []Shape) -> float:        --> CompileError: The trait `Shape` is not the type of a value. It cannot be held by `[]Shape`. Use a reference `^Dyn[Shape]`.
fn sum(xs []^Dyn[Shape]) -> float:  -- shapes of different types
```

A type template is not a generic type, so `fn size(c MyContainer)` is a compile error. Use an inferred parameter instead. It also works when the template is composed (`?MyContainer[%T]`):
```cy
fn size(c MyContainer[%T]) -> int:
    return type.size(type.of(c))
```

## Compile-time types.
Some types can only be used at compile-time.

### `type` type.
A `type` represents a compiler type symbol and only exists at compile-time.

### `fnsym` type.
An `fnsym` represents a compiler function symbol that can be expanded to a runtime function pointer or a function call. It can be used as a parameterized value:
```cy
type IntMap[K Any, const HASH fnsym(K) -> int] struct:
    slots []int

fn (&IntMap[]) get(key K) -> int:
    return self.slots[HASH(key) % self.slots.len()]

fn my_hash(s str) -> int:
    return s.len()

m := IntMap[str, my_hash]{slots: {10, 20, 30}}
print(m.get('ab'))    --> 30
```
An `fnsym` is not a run-time value. A function parameter or return type of `fnsym` is a compile error that suggests a `const` template parameter or a function type `fn(K) -> int`.

### `EvalStr` type.
`EvalStr` can be expanded to a `str`, `[]byte`, zero terminated `Ptr[byte]`, `int`, or `byte`.

### `EvalInt` type.
`EvalInt` can be expanded to different integer types. Currently, it has the extent of an `int` type.

## Attributes.
An attribute annotates the declaration that follows it. It is written as `#[name]` or `#[name='value']`, on the line before the declaration or on the same line:
```cy
#[inline]
fn add(a int, b int) -> int:
    return a + b

#[extern] global environ Ptr[Ptr[byte]]
```

| Attribute | Applies to | Purpose |
| -- | -- | -- |
| `#[inline]` | function | Calls are inlined in bytecode with a larger size limit. |
| `#[bind]` | function, type, global | The declaration is provided by the host or by a compiler hook. See [`#[bind]` hooks](#bind-hooks). |
| `#[extern]` | function, global | The declaration is a C symbol. `#[extern='name']` gives the symbol name. See [FFI](#ffi). |
| `#[unsafe]` | function | The function is exempt from checks on borrow containers. Reserved for the builtin modules. |
| `#[consteval]` | function | The function is only evaluated at compile-time. Reserved for the builtin modules. |
| `#[reserve]` | function | Reserves the name for a declaration that the compiler provides. Reserved for the builtin modules. |
| `#[view]` | function | A variable or field that cannot be copied is borrowed, not moved, when it is the argument of an inferred parameter (`x %T`). See [Moving](#moving). |
| `#[cond=expr]` | function, global, `use` | The declaration exists only when the compile-time condition is `true`. |
| `#[call]` | | Reserved. |

An unknown attribute name is a parse error: `Unknown attribute.`

An attribute that is reserved for the builtin modules is a compile error in a script: 'The `#[consteval]` attribute is reserved for the builtin modules.'

A declaration that `#[cond]` skips is not declared. Using its name is a compile error unless another declaration of that name exists:
```cy
#[cond=meta.system() == .windows]
fn sep() -> str:
    return '\\'

#[cond=meta.system() != .windows]
fn sep() -> str:
    return '/'
```

The condition of a method of a template type can use the template parameters. The method exists only in the instances that satisfy the condition:
```cy
type Box[T Any] struct:
    x T

#[cond=type.is_copyable(T)]
fn (&Box[]) dup() -> T:
    return self.x
```

# Modules.
<table><tr>
<td valign="top">

* [Main module.](#main-module)
* [Main function.](#main-function)
* [Builtin modules.](#builtin-modules)
  * [Reading input.](#reading-input)
  * [Running programs.](#running-programs)
  * [Terminal colors.](#terminal-colors)
  * [Keys and menus.](#keys-and-menus)
  * [Signals.](#signals)
  * [Files and directories.](#files-and-directories)
  * [TCP connections.](#tcp-connections)
  * [Unix sockets and UDP.](#unix-sockets-and-udp)
  * [DNS queries.](#dns-queries)
  * [WebSocket clients.](#websocket-clients)
  * [HTTP requests.](#http-requests)
  * [HTTP server.](#http-server)
  * [Base64 and hex.](#base64-and-hex)
  * [Hashes.](#hashes)
  * [Encryption and passwords.](#encryption-and-passwords)
  * [URLs.](#urls)
  * [JSON and TOON.](#json-and-toon)
  * [CSV.](#csv)
  * [XML.](#xml)
  * [Binary data.](#binary-data)
  * [CBOR.](#cbor)
  * [CoAP.](#coap)
  * [Redis.](#redis)
  * [PostgreSQL.](#postgresql)
  * [MySQL.](#mysql)
  * [SQLite.](#sqlite)
  * [TLS sessions.](#tls-sessions)
  * [Number arrays.](#number-arrays)
  * [Compression.](#compression)
  * [Archives.](#archives)
  * [Regular expressions.](#regular-expressions)
  * [Parsing expression grammars.](#parsing-expression-grammars)
  * [Paths.](#paths)
  * [Globs.](#globs)
  * [Math.](#math)
  * [Dates and times.](#dates-and-times)
  * [Cron schedules.](#cron-schedules)
  * [Random numbers.](#random-numbers)
  * [Retrying and repeating.](#retrying-and-repeating)
  * [Semantic versions.](#semantic-versions)
  * [Logs.](#logs)
* [Importing.](#importing)
  * [Import file.](#import-file)
  * [Import URL.](#import-url)
  * [Import all.](#import-all)
  * [Circular imports.](#circular-imports)
  * [Destructure import.](#destructure-import)
* [Exporting.](#exporting)
* [Symbol visibility.](#symbol-visibility)
* [Symbol alias.](#symbol-alias)
* [Structuring a script.](#structuring-a-script)
  * [Types that hold the rules.](#types-that-hold-the-rules)
  * [Failures as values.](#failures-as-values)
  * [Decide, then act.](#decide-then-act)
  * [When to leave it out.](#when-to-leave-it-out)

</td><td valign="top">

</td>
</tr></table>

[^top](#table-of-contents)

Modules have their own namespace of static symbols. By default, importing another Cyber script returns a module with its declared symbols.

## Main module.
The main module can contain top-level imperative statements if no main function is declared.
An imported module that contains top-level statements returns an error:
```cy
-- main.cy
print('ok')

-- foo.cy
print('not ok')         
-- error: A module that is imported cannot have statements at the top level.
```

## Main function.
The main module can contain a main function. It's the starting point for a program:
```cy
fn main():
    print('program start')
```

The main function can return a result type. `expr!` in its body then returns the error from `main`. An error that `main` returns panics, like `expr!` at the top level, and the `cyber` command ends with exit code 1. The same holds for a `main` that returns `error`:
```cy
use os

fn main() -> !void:
    src := os.read_file('missing.txt')!
    print(src)

--> panic: Unwrapped the error `error.NotFound`.
```

A program that takes arguments reads them with `os.args()`, whose first element is the script. `eprint` writes to stderr, and `os.exit(code)` ends the program. `os.exit` returns `never`, so it can be the default of `?else` and `!else`:
```cy
use os

fn main() -> !void:
    args := os.args()[1..]
    if args.len() != 2:
        eprint('Give the cost and the place, such as `19.99 US-CA`.')
        os.exit(1)
    cost := parse_cost(args[0]) ?else os.exit(1)
    print(cost)
```
A function that can fail to read its input and can also find no answer returns `!?T`. The caller unwraps the error with `!` and the option with `?else`:
```cy
fn ask_count() -> !?int:
    line := os.input('How many? ')! ?else return none
    return int.parse(line.trim()) !else none

fn main() -> !void:
    n := ask_count()! ?else os.exit(1)
```

`os.parse_args(opts)` reads options in the form `-name` and `-name=value`, where `opts` are the names without the hyphen.
The other arguments go to `rest` in order, the script path first. `os.parse_args(opts, list)` reads a given list instead
of `os.args()`:
```cy
use os

args := os.parse_args({'min', 'dry'})
min := int.parse(args.get('min') ?else '1') !else os.exit(1)
dry := args.contains('dry')
for args.rest[1..] |path|:
    print(path)
```
These rules decide what is an option and what is an argument:
* The value is joined with `=`: `-min 3` gives `min` the value `''` and puts `3` in `rest`.
* `--` ends the options.
* `-` alone and a number (`-5`, `-.5`, `-1e3`, a digit or `.` after the `-`) are arguments. `-inf` and `-nan` are
  options.

An argument that starts with `-` and is not in `opts` prints 'Unknown option `-x`. Options: -min, -dry. ...' to stderr and
ends the program with status 2, like Python `argparse` and Go `flag`. This happens before the script can print its own
usage. `--min=3` gets the hint 'Write `-min` with one hyphen.'

## Builtin modules.
Builtin and std modules come with Cyber. See the [API docs](api.html), and the [module pages](std/README.md) for what each standard module is for and what goes wrong.

### Reading input.
The `os` module reads stdin, whether it is a terminal where someone types or a pipe (`cat data.txt | cyber app.cy`). `os.input(prompt)` prints the prompt without a line break and reads a line. Like `read -p` of a shell, it prints the prompt only when stdin is a terminal. A pipe is not asked, and the output stays clean for the next program.

`os.read_line()` reads a line without a prompt. Both functions return the line without its line break (`\n` or `\r\n`), and `none` at the end of the input. The input ends when a pipe or a file runs out, or after Ctrl-D (Ctrl-Z and Enter on Windows) at a terminal:
```cy
use os

name := os.input('Name: ')! ?else 'stranger'
print('Hello, %{name}.')

while os.input('> ')! |cmd|:
    if cmd == 'quit':
        break
    print('you typed `%{cmd}`')
```
`os.stdin_lines()` gives the lines for a `for` loop, whose `else |err|:` block handles an error. `os.read_stdin()` returns the rest of the input as one string. The functions that read stdin return `os.Error` as their error (`os.Error!?str` for a line):
```cy
-- cat names.txt | cyber upper.cy
for os.stdin_lines() |line|:
    print(line.upper())
else |err|:
    eprint(err)
```
`os.read_password(prompt)` reads a line without showing what is typed when stdin is a terminal. The terminal is set back when the line is read, and also when Ctrl-C ends the program. From a pipe it reads a line as `input` does, without the prompt.

`os.stdin().is_terminal()` tells a terminal from a pipe or a file. `os.stdout().is_terminal()` tells whether the output is shown or goes on to another program.

Stdin is one stream for the whole process, and every read of it goes through one buffer. You can therefore use `read_line`, `input`, `stdin_lines`, `read_stdin` and the `File` methods of `os.stdin()` (`read`, `read_line`, `read_all`) one after another without losing input. `close()` of `os.stdin()`, `os.stdout()` or `os.stderr()` leaves the stream open.

While a script waits for input on Linux or macOS, the host can stop it (`cl_vm_interrupt`).

A line can be as long as memory allows. For a file other than stdin, `File.read_line()` reads one byte at a time so that it consumes nothing past the line. To read many lines of a file, use `io.Scanner(&file).next_line()`.

At a terminal, a prompt can ask again after a wrong answer. From a pipe there is no one to ask, so a wrong first line ends the loop. With a parse function as a parameter, one `ask` works for every type:
```cy
fn ask(prompt str, parse Func[fn(str) -> ?%T]) -> !?T:
    while os.input(prompt)! |line|:
        if parse(line) |v|:
            return v
        if !os.stdin().is_terminal():
            return none
    return none

fn parse_count(text str) -> ?int:
    n := int.parse(text.trim()) !else return none
    return if (n > 0) n else none

n := ask('How many? ', parse_count)! ?else os.exit(1)
word := ask('Word: ', |line| parse_word(line, 2))! ?else 'none'
```
A loop over prompts that ends at a blank line:
```cy
while os.input('Card number: ')! |line|:
    if line.trim().len() == 0:
        break
    all_ok = check(line) and all_ok
```
A text tool takes its text from the arguments, or else reads it a line at a time. At a terminal it prompts and stops at an empty line. From a pipe it reads every line and prints no prompt, so `echo 'abc' | cyber reverse.cy` prints only the answer:
```cy
fn main() -> !void:
    args := os.args()[1..]
    for args |text|:
        print(reverse(text))
    if args.len() > 0:
        return
    terminal := os.stdin().is_terminal()
    while os.input(if (terminal) 'Text: ' else '')! |line|:
        if terminal and line.len() == 0:
            break
        print(reverse(line))
```
`os.stdout().write_all(s)` writes without a line break. At a terminal, `\r` goes back to the start of the line and `\e[K` clears the rest of it, so a countdown rewrites one line. `\a` rings the bell:
```cy
out := os.stdout()
if out.is_terminal():
    out.write_all('\rRings in %{left.format()}\e[K')!
```

### Running programs.
`os.cmd` makes a command: a program and its arguments. A `Cmd` is a value. Its methods return a new command, and nothing starts until a method such as `run`, `read`, `run_status`, `start` or `start_pty` is called:
```cy
use os

-- The stdout of a program.
branch := os.cmd({'git', 'rev-parse', '--abbrev-ref', 'HEAD'}).read()!.trim()

-- A pipe joins the stdout of one program to the stdin of the next.
top := os.cmd({'du', '-sk', dir}).pipe(os.cmd({'sort', '-rn'})).read()!

-- A working directory and an environment variable. The output goes to the terminal.
os.cmd({'make', 'test'}).dir('build').env('CI', '1').run()!

-- Text for stdin. `run_status` returns the exit code instead of an error.
res := os.cmd({'grep', '-c', 'TODO'}).stdin(text).run_status()!
if res.code != 0:
    eprint(res.err)

-- Files for the streams, and a time limit in milliseconds.
os.cmd({'make'}).stdout_file('build.log').stderr_append('errors.log').timeout(time.minutes(1)).run()!
```
There is no shell. An argument reaches the program as it is, with its spaces, quotes and `$`, so a file name or other text from outside cannot turn into more arguments or another command. The list of arguments is built like any list: `os.cmd([]str{'grep', '-n', pattern} + files)`.

A program name without a `/` is looked up in `PATH` as it is when the command starts, so a `PATH` that `os.set_env` set counts. Empty entries of `PATH` are skipped, and the current directory is looked in only when `PATH` names it (`.`), on Windows too. A relative entry is taken in the directory that `dir` gives. A program that is not found is `error.NotFound` and one that may not be executed `error.PermissionDenied`, before any program of a pipeline starts. `os.which(name) -> ?str` returns the path that `os.cmd` would run, or `none`, like `which` in the shell:

```cy
if os.which('rg') == none:
    panic('This script needs ripgrep (rg).')
```

On Windows `which` and `cmd` try the extensions of `PATHEXT` that can be run (`.com`, `.exe`, `.bat`, `.cmd`) in its order, and add the one found in lower case, as Go does: `which('cmd')` and `which('cmd.exe')` give the same path. A name with a path separator is a path: `which` returns it as it is when it names a file that may be executed, and `none` for a directory.

| Method | Starts the command and |
|---|---|
| `run() -> RunError!void` | waits for it. stdin, stdout and stderr are those of this process. |
| `read() -> RunError!str` | returns the stdout of the last program. stderr is that of this process. |
| `run_status() -> CmdError!ExecResult` | returns the stdout of the last program, the stderr of all programs and the exit code (`out`, `err`, `code`). |

`run` and `read` return `error.ExitStatus` when a program ends with an exit code other than 0 or is stopped by a signal. With `run_status` that is not an error. Its `code` is 0 when every program succeeded, and otherwise the code of the last program that failed. For a program that a signal stopped, the code is 128 plus the signal number. On Windows the code is the whole exit code of the program, unsigned, as `%ERRORLEVEL%` shows it: `exit 256` is 256, and a program that Ctrl-C ended is 3221225786 (`STATUS_CONTROL_C_EXIT`).

A pipeline fails when any of its programs fails. A program that is stopped because the next one closed its input counts as succeeded, like `yes` in front of `head -1`.

When a program cannot be started, all three methods return an [OS error](#os-errors): `error.NotFound` for a missing program or working directory, `error.PermissionDenied`, or `error.InvalidArgument` for an empty list of arguments.

Captured output is limited to 10 MiB for stdout and for stderr. When there is more, the method returns `error.TooBig` and the programs are stopped. A pipeline has at most 16 programs.

On Windows, this process carries the data between the programs of a pipeline, so a pipeline that `detach` started breaks off when this process ends. When a program there writes on after the next one ended, its exit code counts as 0, as the end by `SIGPIPE` does on other systems.

The errors are error sets of `os`. `os.CmdError` is `os.Error || os.OutputError`: the [OS errors](#os-errors) and `TooBig`. `os.RunError` is `os.CmdError || os.ExitError` and adds `ExitStatus`. The methods that check the exit code return `os.RunError` (`run`, `read`, `Process.wait`). The other methods, `start` and `detach` among them, return `os.CmdError`.

In these error sets, `TimedOut` means that the time limit of `timeout` passed. `Interrupted` means that the host asked the VM to stop and the thread keeps running.

`dir(path)` and `env(name, value)` apply to the programs that the command has when they are called, so `a.dir('x').pipe(b)` runs only `a` in `x`. A program gets the environment of this process as it is when the command runs, with the variables of `env` on top.

`stdin(text)` gives the first program its input. Without it, `read` and `run_status` give an empty input. In `a.pipe(b)` the input is that of `a`, and text that `stdin` gave to `b` is not used.

| Method | Sends |
|---|---|
| `stdin_file(path)` | the file to the stdin of the first program, in place of the text of `stdin`. |
| `stdout_file(path)`, `stdout_append(path)` | the stdout of the last program to the file, which is emptied or added to. |
| `stderr_file(path)`, `stderr_append(path)` | the stderr of the programs that the command has so far to the file. |
| `stderr_to_stdout()` | the stderr of the programs that the command has so far where their stdout goes, like `2>&1`: into the pipe to the next program, into what `read` or `start` reads, into the file of `stdout_file`, or to the stdout of this process. |

The files are opened when the command runs, before any program starts. A relative path is relative to the working directory of this process, not to that of `dir`. A file that cannot be opened is an OS error, like a program that cannot be started.

In `a.pipe(b)` the stdout is that of `b`. A stream that goes to a file is not in the result of `run_status`, and `read` of a command whose stdout goes to a file is `error.InvalidArgument`.

Programs that send stderr to the same file write to it together. On Windows, this process joins the streams that go to one place. What stdout and stderr get at nearly the same time can therefore change places there, even inside a line.

`timeout(d)` limits how long the command runs. When it has run for the `Duration` `d` (rounded up to milliseconds), its programs are stopped (`SIGKILL`, `TerminateProcess`), and `run`, `read` and `run_status` return `error.TimedOut`. The programs that a program started itself are not stopped. In `a.pipe(b)` the limit is the shorter one. A limit of 0 or less is `error.InvalidArgument`.

When the host of an embedded VM asks it to stop (`cl_vm_interrupt`), a running command stops its programs too.

`start()` starts the command and returns it as a `Process` while it runs. You can then read the stdout of the last program while it is written:
```cy
p := os.cmd({'tail', '-f', 'app.log'}).timeout(time.minutes(1)).start()!
while p.read_line()! |line|:
    if line.contains('ready'):
        break
p.kill()
code := p.wait_code()!
```

| Method | |
|---|---|
| `read_line() -> CmdError!?str` | returns the next line without its line break (`\n` or `\r\n`), or `none` at the end of the output. |
| `read_all() -> CmdError!str` | returns the rest of the output. |
| `lines() -> ProcessLines` | the lines for `for p.lines() \|line\|: ... else \|err\|: ...`. |
| `wait() -> RunError!void` | waits for the end, with the errors of `run`. Output that was not read is dropped. |
| `wait_code() -> CmdError!int` | waits for the end and returns the exit code, like `code` of `run_status`. |
| `kill()` | stops the programs that still run. `wait` then returns `error.ExitStatus`. |
| `pid() -> int` | the process id of the last program. |

stderr is that of this process. Without `stdin` or `stdin_file`, the first program reads an empty input. A command whose stdout goes to a file cannot be started this way (`error.InvalidArgument`). The time limit counts from `start`. Once it passes, `read_line` and `wait` return `error.TimedOut`.

`lines()` gives the lines for a `for` loop, whose `else |err|:` block handles an error such as `error.TimedOut`.

A `Process` is not copied. When it goes away before the command ended, its programs are stopped. This happens even when the eval ends with a panic or an interrupt, and when the spawned thread that made the `Process` panics.

A thread that keeps running after the host asked the VM to stop, such as a `@deinit` that runs to its end, gets `error.Interrupted` from a command whose programs were stopped.

Commands started one after another run at the same time. An `Array[os.Process]` keeps them, and a loop over it waits for each:
```cy
procs := Array[os.Process]{}
for []str{'a.txt', 'b.txt', 'c.txt'} |f|:
    procs.append(os.cmd({'gzip', '-k', f}).start()!)
failed := 0
for procs |&p|:
    if p.wait_code()! != 0:
        failed += 1
print('%{failed} of %{procs.len()} failed')
```

`detach() -> CmdError!int` starts the command and returns without waiting. It is for a program that keeps running on its own, such as a server. It returns the process id of the last program. stdin is empty unless `stdin` or `stdin_file` gives one, and stdout and stderr are dropped unless they go to a file.

The programs are not stopped when the eval or the VM ends, nor by `cl_vm_interrupt`. On POSIX they are in a process group of their own, so a Ctrl-C at the terminal does not reach them. A time limit with `detach` is `error.InvalidArgument`.

On Windows, a file that is added to (`stdout_append`, `stderr_append`) or that two streams share (`stdout_file(path).stderr_to_stdout()`) is `error.Unsupported` with `detach`. This process writes such a file for the programs, and could not do so after its end. Send stdout and stderr to a new file each:
```cy
pid := os.cmd({'python3', '-m', 'http.server', '8000'}).stdout_file('out.log').stderr_file('err.log').detach()!
```

#### Programs in a terminal.

Some programs act differently when their output is not a terminal. They leave out colors and progress, buffer their output, or refuse to run (`ssh` asking for a password, `sudo`, a REPL). `start_pty(opts) -> CmdError!Pty` starts the command with a new pseudo terminal as its stdin, stdout and stderr, as Python's `pty.spawn`, Node's `node-pty` and Rust's `portable-pty` do. The program sees a terminal (`isatty`), and what `write` sends reaches it as if it was typed:
```cy
t := os.cmd({'python3', '-q'}).start_pty({cols: 100, rows: 30})!
prompt := t.read(time.seconds(5))!
t.write('print(6 * 7)\n')!
t.write('exit()\n')!
out := t.read_all()!
t.wait()!
```

| Method | |
|---|---|
| `read() -> CmdError!?str` | waits for output and returns what came, at most 64 KiB, or `none` at the end of the output. |
| `read(timeout) -> CmdError!?str` | the same, but returns `''` when nothing came in `timeout`. A `timeout` of 0 takes what is there. |
| `read_all() -> CmdError!str` | returns the rest of the output. Over 10 MiB is `error.TooBig`. |
| `write(text) -> CmdError!void` | types `text` and waits until all of it was taken. |
| `resize(cols, rows) -> CmdError!void` | sets the size of the terminal. The program gets `SIGWINCH`. |
| `wait() -> RunError!void` | waits for the end, with the errors of `run`. Output that was not read is dropped. |
| `wait_code() -> CmdError!int` | waits for the end and returns the exit code, 128 plus the signal for a signal. |
| `kill()` | stops the process group of the program (`SIGKILL`). |
| `pid() -> int` | the process id of the program, which is also that of its process group and session. |

The terminal starts as a terminal does. It echoes what is written, so the input comes back in the output, and the line breaks of the program come as `\r\n`. stdout and stderr are one stream, in the order they were written. `read` returns what is there, not lines, because a prompt has no line break. A chunk can end inside a UTF-8 sequence, so join the chunks before you look at characters. `'\x03'` is Ctrl-C, which the terminal turns into `SIGINT` for the program, and `'\x04'` at the start of a line is Ctrl-D, the end of the input. A terminal cannot close its input like a pipe.

`opts` is a `PtyOptions` with `cols` and `rows`, 80 and 24 when left out (`start_pty()`), each from 1 to 65535. `TERM` is `xterm-256color`, because this terminal is the one of the program, not the terminal of this process. `env('TERM', 'dumb')` asks for plain output. `dir`, `env` and `timeout` apply as they do for `start`, and the time limit counts from `start_pty`: once it passes, `read`, `write` and `wait` stop the program and return `error.TimedOut`. A command with more than one program (`pipe`), or with a stream that goes to text or a file (`stdin`, `stdout_file`, `stderr_to_stdout`, ...), is `error.InvalidArgument`, since the terminal takes all three streams.

On Linux the output ends when every process that has the terminal closed it, so a program that leaves a process behind (`sleep 60 &`) keeps `read` waiting. On macOS it ends with the program. `wait` returns when the program itself ends. A `write` that waits for room keeps what the program writes meanwhile for the next `read`, so a long input does not stall on output that nobody read, up to 10 MiB (`error.TooBig`). The terminal may drop part of the echo of a long input. A `Pty` is not copied. When it goes away while the program runs, the terminal is hung up and the process group of the program is stopped, even when the eval ends with a panic or an interrupt. In a fiber, only the fiber waits for the terminal.

The program is in a session of its own, with the terminal as its controlling terminal, so a Ctrl-C at the terminal of this process does not reach it. On Windows the terminal is a pseudo console (ConPTY, Windows 10 1809 and later), which sends escape sequences of its own, such as one that clears the screen, so look into the output rather than compare it whole. The program must be an `.exe` or `.com`: a batch file is `error.InvalidArgument`, because `cmd.exe` would take its arguments apart by rules of its own; run `os.cmd({'cmd', '/c', ...})` when you mean it. Ctrl-C reaches the program as `CTRL_C_EVENT` even when this process was started with Ctrl-C ignored (a CI runner, some editors), as it does in a new window. There `kill` ends the program with code 1 (not what it started), a size is at most 32767, and in a fiber the wait looks at the terminal every 10 ms. A `write` there returns `error.TooBig` when the program's output filled 10 MiB that nobody read, as on the other systems. In wasm `start_pty` is `error.Unsupported`. Matching the output against patterns (`expect`), a screen that the escape sequences draw, and raw mode are left to packages.

The older `os.exec(args)` runs one program and returns its `ExecResult`, like `os.cmd(args).run_status()`. It panics when the program cannot be started or run to its end, as when its output is too big.

### Environment variables.
`os.get_env(name)` returns a variable or `none`, and `os.set_env(name, value)` and `os.unset_env(name)` change the environment of this process, which `os.cmd` passes on. `os.load_env_file(path)` sets the variables of a `.env` file, as Node's `process.loadEnvFile` and python-dotenv do. A variable that is already set keeps its value, so the real environment wins over the file; `{override: true}` turns that around:
```cy
try:
    os.load_env_file('.env')!
else |err|:
    if err != error.NotFound:
        panic('Cannot read .env: %{err}')
url := os.get_env('DATABASE_URL') ?else 'postgres://127.0.0.1/dev'
```
`os.parse_env(text)` returns the variables as a `Map[str, str]` without setting them. The file has one `NAME=value` a line:
```sh
# A comment line.
export PORT = 8080        # `export` and the spaces are dropped; a ` #` starts a comment.
GREETING="Hello\nworld"   # `\n`, `\r`, `\t`, `\\` and `\"` in double quotes.
PATTERN='C:\dir\*.txt'    # Single quotes and backticks keep the text as it is.
KEY="-----BEGIN KEY-----
abc
-----END KEY-----"
```
A `#` without a space before it is part of the value (`URL=http://h/#top`), unlike Node. `${NAME}` is not expanded. Anything else, such as a line without `=`, a quote that does not end or a NUL byte in a value, is `error.Syntax`, and nothing is set; an `os.EnvDiag` as the last argument gets the line and the message ('Expected `=` after the name on line 2.').

### Terminal colors.
The `term` module styles text for a terminal. It has `term.red(text)`, `green`, `yellow`, `blue`, `gray`, `bold` and `dim`, and `term.style(text, {fg: .cyan, bg: .black, bold: true, dim: false, italic: false, underline: false})` for the rest. A style is written only when the output goes to a terminal that shows it. `cyber app.cy > out.txt` and a pipe therefore get plain text, as with Node's `util.styleText`.

Environment variables can change this. `NO_COLOR` (set and not empty) turns colors off, and `FORCE_COLOR` (set, not empty and not `0`) turns them on (no-color.org). `TERM=dumb` turns them off. `NO_COLOR` is looked at first, then `FORCE_COLOR`, then `TERM`.

For text that goes to `eprint`, ask about stderr:
```cy
use term

print('%{term.green('ok')}  build')
eprint(term.style('warning:', {fg: .yellow, bold: true}, .stderr) + ' the cache is old')
```
Each part of a style is turned off on its own (`\x1b[39m` ends the color, not everything), so a styled word can sit in a line of another style. On Windows the console is asked to take the codes.

Three more functions work with the codes:
- `term.paint(text, style)` always writes the codes.
- `term.strip(text)` removes escape codes (CSI and OSC sequences), for the length of what a line shows.
- `term.color_enabled(.stdout)` tells whether `style` writes the codes.

`term.size()` returns the `columns` and `rows` of the terminal, or `none` when there is none. The terminal is that of stdout, or of stderr when stdout is not one. `term.width()` returns the columns, or 80. `COLUMNS` and `LINES` come first, as in Python's `shutil.get_terminal_size`. Without a terminal, `size()` needs both of them and `width()` needs only `COLUMNS`:
```cy
print('-'.repeat(term.width()))
```

`term.display_width(text)` returns the columns that text takes, for text that lines up in columns. `str.count()` counts
code points, so a cell with Hangul or CJK characters would shift a table. A wide or fullwidth character (East Asian Width
`W` or `F`, most emoji too) takes 2. A combining mark, a format character such as a zero-width space, a control character
and an escape sequence take 0, and so do the vowel and final consonant of a decomposed Hangul syllable (the form of
macOS file names). A skin tone after an emoji takes 0, and the variation selector 16 (U+FE0F) widens the character of 1
column before it to 2, as in `1️⃣`. An emoji sequence joined with ZWJ counts each of its emoji. The data is Unicode
18.0.0:
```cy
use term

cell := '한글'
print(term.display_width(cell))                         --> 4
print(cell + ' '.repeat(8 - term.display_width(cell)) + '|')  -- pads to 8 columns
```

### Text in columns.
`term.wrap`, `term.slice` and `term.truncate` fit text to a number of columns as `display_width` counts them, and keep its styles: a style that goes on past a line break is turned off at the end of the line and on again on the next, so each line shows right alone:
```cy
use term

print(term.wrap('Fits text to the width of the terminal, at spaces.', 20))
--> Fits text to the
--> width of the
--> terminal, at spaces.
print(term.truncate('a-very-long-file-name.txt', 12))   --> a-very-long…
print(term.slice(term.red('hello'), 1, 3))              -- `el`, in red
```
`term.table(rows)` lines up rows in columns with the first row as the header, and returns the text, so that a test can compare it. `align` sets how each column lines up, and `border: true` draws box lines as Node's `console.table` does:
```cy
use term

print(term.table({{'file', 'lines'}, {'main.cy', '120'}, {'util.cy', '8'}}, {align: {.left, .right}}))
--> file     lines
--> -------  -----
--> main.cy    120
--> util.cy      8
```
`term.progress(total, label)` draws a bar on stderr, and only when stderr is a terminal (`term.interactive(.stderr)`), so a log or a pipe gets nothing:
```cy
use term

files := {'a', 'b', 'c'}
bar := term.progress(files.len(), 'copying')
for files |f|:
    bar.add(1)
bar.finish()
```
`term.clear_line()`, `term.cursor_up(n)`, `term.hide_cursor()` and the like return escape codes to print, for a display of your own. Print them only when `term.interactive(stream)` is true. Unlike `color_enabled`, it ignores `NO_COLOR`, which is about colors.

### Keys and menus.
`term.select(prompt, items)` lets the user pick an item with the arrow keys and Enter, and `term.confirm(prompt)` asks a yes-or-no question that one key answers. Both draw on stderr, so `$(cyber pick.cy)` takes only what the program prints. When stdin is not a terminal, `select` lists the items with numbers and reads a line, and `confirm` reads `y` or `n`:
```cy
use term

targets := {'staging', 'production'}
if term.select('Deploy to?', targets)! |i|:
    if term.confirm('Deploy to %{targets[i]}?')!:
        print('deploying')
```
`term.raw()` puts stdin in raw mode for a display of your own: each key comes as it is pressed and is not shown. `read()` returns a `term.Key`, or `none` at the end of the input, and `key.name()` gives one name to `switch` on, such as `'a'`, `'A'`, `'space'`, `'enter'`, `'up'`, `'f5'`, `'ctrl+c'`, `'alt+x'` or `'shift+tab'`:
```cy
use term

keys := term.raw()!
while keys.read()! |key|:
    switch key.name():
        case 'up', 'k': print('up')
        case 'down', 'j': print('down')
        case 'q', 'escape': break
        else: pass
```
The terminal goes back as it was when the value ends, and also when the program calls `os.exit`, panics or ends by Ctrl-C. Ctrl-C keeps its signal, so it still ends the program or reaches an `os.Trap`; `term.raw({signals: false})` reads it as the key `'ctrl+c'`, and Ctrl-Z and Ctrl-\ too. Ctrl-Z stops the program with the terminal as it was, and raw mode comes back when the shell continues it. Output works as usual in raw mode: `print` starts a new line. `term.read_key()` reads one key with raw mode on only for it, for "press any key". A raw value on a pipe is `error.NotTerminal`. The keys come from the buffer of `os.input`, so what `input` read past its line is not lost. A lone Escape is told apart from the start of a sequence by a wait of 50 ms. `term.parse_keys(bytes)` reads the keys in bytes, as from an `os.Pty`.

### Differences.
The `diff` module finds the lines that two texts do not share, with the shortest edit script as `git diff` finds it. `diff.unified(a, b)` writes it in the format of `diff -u`, and `diff.apply(text, patch)` applies such a patch, one that `diff`, `git diff` or `unified` wrote:
```cy
use diff
use os

old := os.read_file('config.toml')!
new := old.replace('debug = true', 'debug = false')
patch := diff.unified(old, new, {from: 'a/config.toml', to: 'b/config.toml'})
if patch.len() == 0:
    print('no change')
else:
    print(patch)                  -- what a dry run would change
    os.write_file('config.toml', diff.apply(old, patch)!)!
```
`{context: 1}` gives fewer lines around each change. `diff.parse(patch)` reads a patch into a `Patch` for each file, with its hunks and lines, and `apply` takes one `Patch` too. A hunk must find its lines as they are, at its place or further on: a patch that no longer fits is `error.Mismatch`, and `&&diag` says which hunk.

`diff.lines(a, b)` gives the edits themselves: runs of lines that are `equal`, that `delete` removes from `a` or that `insert` adds from `b`, as ranges of `diff.split_lines(a)` and `diff.split_lines(b)`. `diff.items(a, b)` does the same for two lists:
```cy
use diff

old := []str{'alice', 'bob', 'carol'}
new := []str{'alice', 'carol', 'dave'}
for diff.items(old, new) |e|:
    switch e.op:
        case .delete: print('- %{old[e.a_start..e.a_end].join(', ')}')
        case .insert: print('+ %{new[e.b_start..e.b_end].join(', ')}')
        case .equal: pass
--> - bob
--> + dave
```

### Signals.
A Ctrl-C (SIGINT) or a `kill` (SIGTERM) ends a script at once. To finish the work first, for example to save state or remove a temporary file, catch the signals with `os.trap`. While the `Trap` lives, its signals do not end the process. `trap.try_wait()` returns the next signal that came, or `none`, without waiting, and `trap.wait()` waits for one. When the `Trap` goes away, the signals act as before it, even when a panic ends the eval or the spawned thread that made it.
```cy
use os

trap := os.trap({.interrupt, .terminate})
for paths |path|:
    if trap.try_wait() |sig|:
        save_progress()
        eprint('stopped by %{sig}')
        os.exit(130)    -- as a shell reports a Ctrl-C: 128 + 2
    convert(path)
```
`trap.wait(timeout)` sleeps up to `timeout` (a `Duration`, made with `use time`) but wakes for a signal. A loop that works now and then therefore stops at once:
```cy
while:
    check_site()
    if trap.wait(time.minutes(1)) != none:
        break
```
- A signal that came twice is returned twice. When several came, they are returned in the order of the cases of `os.Signal`: `interrupt`, `terminate`, `hangup`, `quit`, `user1`, `user2`, `window_change`.
- Each `Trap` gets every signal of its own that came after it was made, even when another `Trap` catches the same signal.
- While a `Trap` lives, these do not wake for a signal: `time.sleep`, the reads of `net` and stdin (`os.read_line`, `os.input`, `os.read_password`) and the waits of `os.cmd`. Wait with `wait(timeout)` instead. A Ctrl-C at a prompt is seen after the next Enter, so leave `interrupt` out of a `Trap` around a prompt.
- The Ctrl-C of a terminal also reaches the programs that `os.cmd(...).run()` runs. They end, and `run` returns `error.ExitStatus`.
- `os.pid()` is the id of this process, and `os.send_signal(pid, .terminate)` sends a signal to a process. A `pid` of 0 or less is `error.InvalidArgument`, because it would reach a group of processes.
- On Windows only `interrupt` comes (Ctrl-C and Ctrl-Break), and only `terminate` can be sent, which ends the process at once.

### Files and directories.
`os.read_file(path)` returns the text of a file. It returns `error.Unicode` when the file is not UTF-8, which tells text from a binary file. `os.write_file(path, text)` replaces a file.

`os.open_dir(path)` opens a directory, and `dir.walk()` goes through it and every directory below it, depth-first. A directory comes before what is in it. Each `os.WalkEntry` has a `path`, a `name` and a `kind`. The path is relative to the walked directory and joined with `/` (`\` on Windows). The order inside one directory is the order of the OS, so sort the paths when the order matters:
```cy
use os

-- The text files under `docs`, in order.
dir := os.open_dir('docs')!
var paths []str = {}
walker := dir.walk()
while walker.next()! |e|:
    if e.kind == .file and e.name.ends_with('.md'):
        paths += e.path
paths.sort()
for paths |p|:
    text := os.read_file('docs/' + p) !else continue
    print('%{p}: %{text.lines().len()} lines')
```
`walker.skip()` leaves out what is below the last entry. After a directory, that is everything in it. After a file, it is the rest of the directory of the file (walkdir's `skip_current_dir`, Go's `fs.SkipDir`). This keeps a walk out of directories that it does not want:
```cy
w := os.open_dir('.')!.walk()
while w.next()! |e|:
    if e.kind == .directory and (e.name == '.git' or e.name == 'node_modules'):
        w.skip()
        continue
    if e.kind == .file:
        print(e.path)
```
Symbolic links are listed with the kind `.sym_link` and are not followed. The walker opens a handle of its own. It closes each directory when it has read it, and closes the rest when it is destroyed, so a walk can stop early with `break`.

An error from opening a directory below skips that directory: the next call goes on after it. A walk that should not stop at a directory it cannot read therefore handles the error and goes on:
```cy
while true:
    next := walker.next() !else |err|:
        eprint('Skipped a directory: %{err}')
        continue
    e := next ?else break
    print(e.path)
```
`os.read_dir(path)` lists one directory without going below it. It returns the entries (`os.DirEntry`, with `name` and `kind`) and leaves out `.` and `..`. The entries are sorted by name, by bytes, so `B.txt` comes before `a.txt`:
```cy
use os

for os.read_dir('.')! |e|:
    switch e.kind:
        case .directory: print('%{e.name}/')
        case .file:      print(e.name)
        else:            print('%{e.name} (%{e.kind})')
```
`read_dir` reads the whole directory first. To read a large one an entry at a time, in the order of the OS, take `dir.iterator()` and pass the directory to each `next`:
```cy
dir := os.open_dir('logs')!
iter := dir.iterator()
while iter.next(&dir)! |e|:
    print(e.name)
```

Renaming many files at once goes in two steps: every file first moves into a separate directory, then to its new name. This way a file can take a name that another file of the plan leaves (`scan-3.png` to `scan-2.png` while `scan-2.png` goes to `scan-1.png`).

With `rename_new` neither step replaces a file. A name that the plan could not see as taken (`Name` for `name` on macOS) stops the rename instead of losing a file, and the files that moved go back. `examples/bulk_rename.cy` does this:
```cy
wait := dir + '/.bulk-rename'
os.create_dir(wait)!
moved, done := 0, 0
try:
    for renames |i, r|:
        os.rename_new(dir + '/' + r.from, '%{wait}/%{i}')!
        moved += 1
    for renames |i, r|:
        os.rename_new('%{wait}/%{i}', dir + '/' + r.to)!
        done += 1
else |err|:
    -- Put every file that moved back under its old name.
    for renames[..done] |i, r|:
        os.rename_new(dir + '/' + r.to, '%{wait}/%{i}')!
    for renames[..moved] |i, r|:
        os.rename_new('%{wait}/%{i}', dir + '/' + r.from)!
    os.remove_dir(wait)!
    return err
os.remove_dir(wait)!
```

`os.create_dir(path)` makes one directory, and its parent must be there. `os.create_dir_all(path)` makes the missing directories above it too, and a directory that is already there is no error.

`os.remove_dir(path)` removes an empty directory, and `os.remove_dir_all(path)` removes a directory with everything in it. `os.remove_dir_all(path)` does not follow links. A link inside is removed, not what it points to. A link at `path` is removed itself, even when `path` ends with `/`. A root (`/`, `C:\`) and a path that ends with `.` or `..` are the error `error.InvalidArgument`, and nothing is removed:
```cy
use os

os.create_dir_all('out/2026/12')!
os.write_file('out/2026/12/report.txt', 'done')!
os.create_dir_all('out/2026/12')!     -- already there: no error

os.remove_dir_all('out')!
print(os.file_exists('out'))          --> false
print(os.remove_dir_all('out').unwrap_error())  --> error.NotFound
```

To ask for a file that may not be there yet, use `!else none`, which turns the error into an option. `if ... |x|:` then takes the option apart. A walk of the source copies what is new or changed this way. `examples/copy_tree.cy` keeps a copy of a tree in step like this:
```cy
use os

os.create_dir_all('backup')!
walker := os.open_dir('photos')!.walk()     -- the walker keeps its own handle
while walker.next()! |e|:
    from, to := 'photos/' + e.path, 'backup/' + e.path
    switch e.kind:
        case .directory:
            os.create_dir_all(to)!
        case .file:
            info := os.file_info(from)!
            if os.file_info(to) !else none |old|:
                -- Whole seconds: some file systems keep no more.
                if old.kind == .file and old.size == info.size and old.mtime_sec == info.mtime_sec:
                    continue
            os.copy_file(from, to)!
            os.set_file_mtime(to, info.mtime_sec, info.mtime_nsec)!
        else:
            pass                                -- links and devices are left out
```

`os.temp_dir()` returns the directory for temporary files (`TMPDIR` or `/tmp`, and on Windows `TMP`, `TEMP`, `USERPROFILE` or the Windows directory). `os.make_temp_dir(prefix)` makes a new, empty directory in it, named by the prefix and random characters. Outside Windows only the user can read the new directory. Remove it when done:
```cy
use os

work := os.make_temp_dir('report-')!     -- /tmp/report-k3Xa9Q
os.write_file(work + '/data.csv', 'a,b\n1,2\n')!
-- ... use it ...
os.remove_dir_all(work)!
```

To list the files whose paths fit a pattern such as `src/**/*.cy`, see [Globs](#globs).

`os.hostname()` returns the name of the computer. `os.home_dir()` returns the home directory of the user (`HOME`, and `USERPROFILE` on Windows), or `none` when it is not set, like Go's `os.UserHomeDir`. Outside Windows, a `HOME` that is not an absolute path also gives `none`.

The system tells about itself, like Node's `os.totalmem()` and `os.loadavg()` and Python's `shutil.disk_usage`:
- `os.uptime()` gives the seconds since the system started.
- `os.memory()` gives the `total` and `available` memory of the machine in bytes, and `os.process_memory()` the memory that this process holds (its RSS).
- `os.disk_usage(path)` gives the `total`, `free` and `available` bytes of the file system that holds `path`. `available` is what this user can still write, and is less than `free` when the system keeps some for root.
- `os.load_avg()` gives the load over 1, 5 and 15 minutes, or `none` on Windows.
- `os.user()` gives the `name` of the user and its `uid` and `gid`, which are `none` on Windows.

A script that cron runs every hour can warn when a disk or the memory runs low:
```cy
use os

disk := os.disk_usage('/')!
if disk.available < disk.total / 10:
    print('/ has %{disk.available / (1024 * 1024 * 1024)} GiB left')

mem := os.memory()!
if mem.available < mem.total / 20:
    print('%{os.hostname()} has %{mem.available / (1024 * 1024)} MiB of memory left')

if os.load_avg() |load|:
    if load.five > float(os.num_cpus()):
        print('the load is %{load.five}')
```
`memory` is that of the machine, also in a container with a limit of its own.

`os.cache_dir()` returns the directory for data that a program keeps between runs and that can be made again, such as downloads. The directory depends on the system, as with Go's `os.UserCacheDir`:
- On macOS it is `~/Library/Caches`.
- On Windows it is `LocalAppData`.
- Elsewhere it is `XDG_CACHE_HOME` or `~/.cache`.

The result is `none` when the variables that name the directory are not set. A program keeps its files in a directory of its own there, and makes that directory with `create_dir_all`. The age of a file is the difference between now and its modification time:
```cy
use os
use time

dir := (os.cache_dir() ?else os.temp_dir()) + '/my-tool'
os.create_dir_all(dir)!
path := dir + '/data.txt'

-- Whether the file is there and less than a week old.
fn fresh(path str) -> bool:
    info := os.file_info(path) !else return false
    mtime := time.unix(info.mtime_sec, info.mtime_nsec) !else return false
    return time.now() - mtime < time.hours(24 * 7)
```

`os.file_info(path)` (and `File.info()`) also tells which file a path is. `inode` and `device` together are the same for every name of one file, hard links included, and differ between two files. An `inode` alone repeats on another device, so the pair is the key:
```cy
os.write_file('a.txt', 'x')!
os.write_file('b.txt', 'x')!
a, b := os.file_info('a.txt')!, os.file_info('b.txt')!
print(a.inode == b.inode and a.device == b.device)   --> false
```

`os.file_info` follows a symbolic link and tells of what it points to. `os.link_info` tells of the link itself, whose `kind` is `.sym_link`.

`os.symlink(target, path)` makes a link, like `ln -s target path`. A relative target is relative to the directory of the link, and the target need not be there. `os.read_link(path)` returns the target as it was written:
```cy
os.write_file('notes.txt', 'v1')!
os.symlink('notes.txt', 'latest')!
print(os.read_link('latest')!)            --> notes.txt
print(os.read_file('latest')!)            --> v1
print(os.link_info('latest')!.kind)       --> FileKind.sym_link
print(os.file_info('latest')!.kind)       --> FileKind.file
```
On Windows, making a link needs Developer Mode or the privilege to make links. Without either, it gives `error.PermissionDenied`.

`os.set_file_mode(path, mode)` sets the permission bits, like `chmod`, and `FileInfo.mode` gives them back. A script that a program writes is made runnable this way:
```cy
os.write_file('run.sh', '#!/bin/sh\necho hi\n')!
os.set_file_mode('run.sh', 0o755)!
print((os.file_info('run.sh')!.mode && 0o777).fmt(.oct))   --> 755
```
Windows keeps only whether a file is read-only. A `mode` without the owner write bit (`0o200`) makes it read-only. `FileInfo.mode` is `0o444` or `0o666` there (`0o111` more for a directory), as in Go. A read-only file can still be removed with `os.remove_file`, as on POSIX.

`os.set_file_mtime(path, sec, nsec)` sets the last modification time. It takes the seconds and nanoseconds since the UNIX epoch that `os.FileInfo` has (`mtime_sec`, `mtime_nsec`). To make a copy look as old as the original, give it the time of the original. `time.unix(sec, nsec)` turns that time into a `time.Time`:
```cy
use os
use time

os.copy_file('a.txt', 'b.txt')!
info := os.file_info('a.txt')!
os.set_file_mtime('b.txt', info.mtime_sec, info.mtime_nsec)!
print(time.unix(info.mtime_sec, info.mtime_nsec)!)    -- 2026-12-04T09:30:00Z
```

`os.append_file(path, text)` adds text at the end of a file and creates the file if it is missing. `os.append_file_bytes` adds bytes.

A file opened with `os.open_file(path, .append)` puts each write at the end, even when another process writes to the same file at the same time (`O_APPEND`). One write call goes out whole on a local file system, so a log line written with one `write` does not mix with the lines of another process. `write_all` can take several calls for a long line.

A file opened with `.append` or `.write` cannot be read. `.write` writes from the start of a file that must exist, over what is there. `os.create_file(path)` empties the file first:
```cy
use os
use time

fn log(msg str) -> !void:
    os.append_file('app.log', '%{time.now()} %{msg}\n')!

log('started')!
log('done')!

-- One handle for many lines.
out := os.open_file('app.log', .append)!
for 0..3 |i|:
    out.write_all('line %{i}\n')!
```

`os.rename(src, dst)` renames or moves a file or a directory, and replaces a file at `dst`. It does not cross file systems: there it returns `error.CrossesDevices`, and the way is to copy, then remove the original. On Windows, `rename` does not replace a directory, or a file that is read-only or open.

On Windows, a path can be longer than 260 characters, as on other systems. The file functions of `os`, `os.disk_usage` and `os.watch` give a path of 248 characters or more, once it is made absolute, the `\\?\` prefix, as Go and Rust do. `os.chdir` takes such a path only when Windows allows long paths (the `LongPathsEnabled` registry setting, or the group policy "Enable Win32 long paths"): `cyber.exe` tells Windows that it can take them. The directory of a command (`os.cmd(...).dir(path)`) stays under 260 characters, since Windows does not start a program in a longer one. A name of more than 255 characters is `error.InvalidArgument` there, and `error.NameTooLong` on Linux and macOS.

`os.copy_file(src, dst)` copies the contents of a file and creates or replaces `dst`. It does not copy the permissions or the times. A directory at `src` is the error `error.IsADirectory`, and the same file at both paths is `error.InvalidArgument`. Neither error changes `dst`:
```cy
use os

os.write_file('notes.txt', 'v1')!
os.copy_file('notes.txt', 'notes.bak')!     -- keep the old one
os.write_file('notes.txt', 'v2')!
os.rename('notes.txt', 'notes.bak')!        -- replaces `notes.bak`, `notes.txt` is gone
print(os.read_file('notes.bak')!)           --> v2
print(os.file_exists('notes.txt'))          --> false
```

`os.rename_new(src, dst)` renames like `rename` but never replaces. When something is at `dst`, it returns `error.AlreadyExists` and changes nothing. The check and the rename are one step, so no other process can put a file there in between. A name that the file system takes for the same counts as there, such as `Notes.txt` for `notes.txt` on Windows or on a macOS volume that ignores case. Asking `os.file_exists(dst)` first leaves a gap between the check and the rename:
```cy
fn keep(name str) -> !void:
    os.rename_new('draft.txt', name) !else |err|:
        print('`%{name}`: %{err}')         --> `notes.bak`: error.AlreadyExists
        return
    print('kept as `%{name}`')

os.write_file('draft.txt', 'new')!
keep('notes.bak')!
```
When both paths name the same file, macOS renames it, so `notes.txt` to `Notes.txt` changes only the case. Linux returns `error.AlreadyExists`. A file system that cannot rename without replacing gives `error.InvalidArgument` on Linux (some network file systems) and `error.Unsupported` on macOS.

`Wyhash` is the 64-bit hash that `Map` uses for strings. `Wyhash.hash(seed, bytes)` hashes bytes at once. A `Wyhash(seed)` takes them in pieces with `update` and gives the hash with `final`, so a file is hashed without holding all of it. The hash is not cryptographic. Two files with the same hash are probably the same, and comparing their bytes makes sure. `examples/dup_finder.cy` hashes the files of the same size this way:
```cy
fn hash_file(p str) -> !int:
    file := os.open_file(p)!
    h := Wyhash(0)
    buf := []byte(64 * 1024, 0)
    while:
        n := file.read(buf.span())!
        if n == 0:
            return h.final()
        h.update(buf[0..n])
```
The pieces may be cut anywhere: the hash is that of all the bytes in order.
```cy
h := Wyhash(0)
h.update('ab'.span())
h.update('c'.span())
print(h.final() == Wyhash.hash(0, 'abc'.span()))   --> true
```

### Watching files.
`os.watch(path)` watches a directory, and every directory under it, for changes. `w.wait()` waits until something changes and returns the changes as a batch, a `[]os.Change`. Each change has a `kind` (`created`, `modified`, `removed`) and a `path`. This program builds again when a source changes:
```cy
use os

w := os.watch('src')!
while:
    for w.wait()! |c|:
        print('%{c.kind} %{c.path}')
    os.cmd({'make'}).run() !else |err|:
        eprint('build failed: %{err}')
```
- A batch ends when no change came for 50 ms (`{debounce: time.millis(200)}` changes this time). When the changes go on, it ends a second after its first change. So an editor that saves a file, or a build that writes many, gives one batch, not one wait for each write.
- In a batch a path comes once, with what happened to it in the end. A file that was made and written is `created`. One that was removed and made again is `modified`. One that was made and removed is left out on Linux and Windows, but on macOS it may come as `removed`.
- A rename is `removed` for the old path and `created` for the new one. So an editor that saves by writing a new file and renaming it over the old one gives `created` for the file, and maybe `removed` for its temporary file. To act on a save, take `created` and `modified` alike.
- `path` is the watched path joined with the name under it (`src/lib/a.cy`), so it is relative when the watched path is. When the watched directory itself is removed, its own path comes as `removed`.
- The kind `rescan` means that the system lost changes, because too many came at once. Look at the watched path again.
- `w.wait(timeout)` returns `none` when nothing changed for `timeout`, and `w.try_wait()` returns what came without waiting. In a fiber only the fiber waits.
- `{recursive: false}` watches the directory without those under it. A path that is a file watches that file only, and its changes carry the path as it was given.
- A watch stops when its `Watcher` goes away. Changes that came before `os.watch` are not reported. After the watched directory is removed or moved away, `wait()` waits on without end. Use `wait(timeout)` where that can happen.
- The systems differ in the details:
  - When a directory is removed or moved, macOS and Windows may tell only of the directory, not of each path under it.
  - When a directory is moved in, Linux tells of each path in it and macOS of the directory.
  - A watch of a file on macOS watches the whole tree of the directory that holds the file, with FSEvents. So watch a file in a small directory rather than one in the home directory.
  - Windows does not tell of a change to the attributes of a directory itself.
- Linux uses inotify, macOS FSEvents and Windows `ReadDirectoryChangesW`. Linux limits the directories that a user watches (`/proc/sys/fs/inotify/max_user_watches`), and a tree beyond the limit is `error.NoSpace`. Changes on a network file system or through some container volumes may not come at all. WebAssembly is `error.Unsupported`.

### TCP connections.
The `net` module connects to servers and listens for clients over TCP. `net.connect(host, port)` takes a name or an address and returns a `net.Conn`. It tries the addresses of a name one by one. A `Conn` is used through these methods:
- `write` sends all of a `str` or bytes.
- `read(buf)` returns the number of bytes that arrived, or 0 once the other side has closed the connection.
- `read_all()` reads until the other side has closed the connection.
- `try_read(buf)` does not wait: it returns `none` when nothing has arrived, and otherwise what `read` would. A pool uses it to see that an idle connection is still open.
- `peer()` returns the address of the other side as a `net.HostPort`: `conn.peer()!.host` is the IP address of a client that `accept` took.

A whois server answers a line with text and closes:
```cy
use net
use time

conn := net.connect('whois.iana.org', 43, {timeout: time.seconds(5)})!
conn.write('example.com\r\n')!
print(str(conn.read_all()!))
```

`{timeout: ...}` limits the time to connect, for all the addresses together. `conn.set_timeout(d)` limits each `read` and `write` after that. Both start as `none`, which waits as long as it takes.

When a name has several addresses, each gets an even share of the time, but at least 2 seconds when there is that much, as in Go. An IPv6 address without a route thus leaves time for the IPv4 one.

The errors are those of `os.Error`: `HostNotFound`, `TimedOut`, `AddressInUse`, and these:
- `ConnectionRefused` when nothing listens on the port.
- `ConnectionReset` when the other side broke the connection.
- `Unreachable` when there is no route, or when the address for `listen` is not of this computer.

An empty name is `error.InvalidArgument`.

`net.resolve(host)` returns the addresses of a name as text (`{'127.0.0.1', '::1'}`), in the order of the system, which often puts IPv6 first. `net.parse_ip` reads them: a link-local IPv6 address comes without its zone. `net.resolve(host, {family: .ipv4})` keeps the addresses of one version (`net.Family`), and a name without one is `error.HostNotFound`.

`net.listen(host, port)` returns a `net.Listener`. The host `'127.0.0.1'` takes connections from this computer alone, and port 0 picks a free port that `port()` tells. `accept()` waits for the next client as long as it takes. After `l.set_timeout(d)` it waits up to that time, and then it is `error.TimedOut`.

A connection and a listener are `NoCopy` and closed when they go out of scope. You can move one to another thread (`spawn`). The thread gets its own handle to the socket, so a server can answer on a thread while the program goes on:
```cy
fn greet(server net.Listener) -> !void:
    conn := server.accept()!
    conn.write('hello\n')!

server := net.listen('127.0.0.1', 0)!
port := server.port()
done := spawn greet(move server)
conn := net.connect('127.0.0.1', port)!
print(str(conn.read_all()!))     --> hello
done.await()!
```
Tasks that `spawn` starts one after another each get a worker thread while the pool has one free. The pool has one thread fewer than the CPUs, and at least 2, so two servers can wait on two threads while the program talks to them. A thread that waits in a socket leaves its place to another ([Worker threads](#worker-threads)), so there can be more threads that wait on the network than CPUs.

A thread that still waits in `accept`, `read`, `write`, `connect`, `recv_from`, `send_to` or an `http` request when the program ends is stopped within about 100 ms. So a server thread that waits for a client does not keep the program from ending, even after a `panic`. A thread that waits this way is also stopped within about 100 ms when a host stops the eval (`cl_vm_interrupt`). To make this possible, a wait is cut into parts of at most 100 ms, and the loop around them stops the thread. The sockets of a stopped thread are closed.

These waits are not cut, and a thread in one of them stops when the call returns:
- a wait for a name: `net.resolve`, and the lookup in `connect`, `listen`, `udp_bind` and `send_to`
- `connect_unix` while the server's queue is full
- a C function that a script calls

The time of `set_timeout` belongs to the handle. A connection that `spawn` moved keeps the time it had, and a `set_timeout` on one side does not change the other.

A `Conn` is an `io.Reader`, so `io.Scanner(&conn).next_line()` reads a line at a time. `next_line(limit)` cuts a line at `limit` bytes, as Python's `readline(limit)` does. A server that sends without a line break then cannot fill the memory.

WebAssembly has no sockets.

`net.split_host_port` splits an address in text, as a server names another one. `'whois.arin.net:4321'` and `'[::1]:8080'` give a `net.HostPort` (`host`, `port`). A missing port, a port out of 0 to 65535 or a bare IPv6 address is `error.InvalidArgument`, as in Go. With a default port the port may be left out: `net.split_host_port('2001:db8::1', 43)` is the address on port 43. `net.join_host_port(host, port)` and `str(hp)` write it back, with an IPv6 address in brackets.

A chain of servers, each of which may send the question on to the next, is a loop over an option. `while next |server|:` runs as long as the last answer named another server. A `Set` of the servers already asked stops a loop of referrals. `examples/whois.cy` follows the `refer:` of IANA to a registry and on to a registrar this way. It shows each answer as it comes, so a referral that fails keeps what came before:
```cy
fn lookup(query str, first net.HostPort) -> !void:
    asked := Set[str]{}
    var next ?net.HostPort = first
    while next |server|:
        key := server.text().lower()
        if asked.contains(key):
            break
        asked.add(key)
        answer := ask(&server, query) !else |err|:
            if asked.size() == 1:
                return err
            eprint('Could not ask `%{server}`: %{err}')
            break
        print('== %{server}')
        print(answer.trim_right())
        next = referral(answer)
```

Work that waits on the network goes faster on several threads, even on more threads than CPUs. Share out the list, give each share to a thread as an argument of `spawn`, and join the lists of records that come back. `examples/port_scanner.cy` tries the ports of a host this way. A refused connection is a closed port. No answer before the time limit, or `error.Unreachable`, is a filtered one. Other errors, such as `TooManyOpenFiles`, are shown for the port:
```cy
fn scan_all(address str, ports []int, workers int, timeout time.Duration) -> []Probe:
    n := if (ports.len() < workers) ports.len() else workers
    shares := [][]int(n, {})
    for 0..ports.len() |i|:
        shares[i % n] += ports[i]
    var tasks []Future[[]Probe] = {}
    for shares |share|:
        tasks += spawn scan(address, share, timeout)
    var res []Probe = {}
    for tasks |task|:
        res += task.await()
    res.sort_by_key(|p| p.port)
    return res
```

`conn.close_write()` ends only the writing side. The other side reads to the end and can still answer, as with `shutdown(SHUT_WR)` in Python. A `close` while bytes from the other side are unread resets the connection, which can cut off what was written last. To avoid that, call `close_write` and read until the other side closes.

### Unix sockets and UDP.
`net.connect_unix(path)` connects to a Unix domain socket, such as the one that a local service like Docker offers. `net.listen_unix(path)` listens on one. They give the same `Conn` and `Listener` as TCP, so `read`, `write`, `set_timeout`, `accept` and `spawn` work as above:
```cy
use net

conn := net.connect_unix('/var/run/docker.sock')!
conn.write('GET /version HTTP/1.0\r\nHost: docker\r\n\r\n')!
print(str(conn.read_all()!))
```
- `listen_unix` makes the file of the socket. It fails with `error.AddressInUse` when the file is already there, even when an earlier server left it. Closing the listener leaves the file: remove it with `os.remove_file(path)` when the server is done.
- A path is at most 103 bytes on macOS and 107 on Linux and Windows. A longer one is `error.NameTooLong`. A file that is not a socket is `error.ConnectionRefused`.
- `net.connect_unix(path, {timeout: d})` limits the wait for a server whose queue of connections is full: Linux waits for a place, macOS refuses at once.

`net.udp_bind(host, port)` returns a `net.UdpSocket` for UDP. `send_to(data, host, port)` sends one datagram. `recv_from(buf)` waits for one and returns a `net.Datagram`: its `size` in `buf` and the `host` and `port` that sent it. A socket that only sends and reads the answers binds port 0 of every address:
```cy
sock := net.udp_bind('0.0.0.0', 0)!
sock.set_timeout(time.seconds(2))!
sock.send_to(query, '192.168.1.1', 53)!
buf := []byte(65535, 0)
d := sock.recv_from(buf.span())!
print('%{d.size} bytes from %{d.host}:%{d.port}')
```
A datagram longer than `buf` is cut to it, which `d.truncated` tells, and 65535 bytes hold any. Over IPv4 one of more than 65507 bytes cannot be sent (`error.InvalidArgument`).

`send_to` uses the first address of a name that has the version of the socket (IPv4 or IPv6). An IPv6 socket sends to an IPv4 address as `::ffff:a.b.c.d`. An IPv4 socket has no way to an IPv6 address (`error.HostNotFound`). Broadcast to `255.255.255.255` is allowed.

The `host` of a datagram from a link-local IPv6 address has its zone, the interface that the address belongs to: `fe80::1%en0`, or `fe80::1%12` on Windows. So `send_to(data, d.host, d.port)` answers it. `net.parse_ip` takes no zone.

A name in `udp_bind` binds only the first of its addresses that can be bound. `'localhost'` is often `::1`, which a datagram to `127.0.0.1` does not reach, so bind `'127.0.0.1'`.

A datagram to a multicast group reaches every socket that joined it. Devices in a local network find each other this way. `join_group(group, iface)` joins on a network interface, and `leave_group` with the same arguments leaves. `d.multicast` tells whether a datagram was sent to a group:
```cy
sock := net.udp_bind('0.0.0.0', 5683, {reuse_port: true})!
sock.join_group('224.0.1.187', 'en0')!
buf := []byte(1500, 0)
while:
    d := sock.recv_from(buf.span())!
    print('%{d.host} asked %{if (d.multicast) 'everyone' else 'this computer'}')
```
- The interface is a name (`en0`, `eth0`), or its number as text (`'12'`), the only way on Windows. Without it, the system picks one. That can be the wrong one on a computer with several networks. An interface that is not there is `error.NotFound`. On macOS an IPv6 group without an interface can be `error.Unreachable`, so name one.
- An IPv4 group needs a socket on `'0.0.0.0'`, and an IPv6 group one on `'::'`. An address that is not a group of the version of the socket is `error.InvalidArgument`. An IPv6 group can name its interface as a zone: `ff02::fd%en0`.
- `{reuse_port: true}` lets several programs of one computer bind the port of a group. Each of them gets a datagram to the group, but only one gets a datagram to the computer.
- `sock.set_multicast({iface: 'en0', hops: 4, loopback: false})` sets how the socket sends to groups: from which interface, how many routers may pass the datagram on (1 by default, which stays in the local network), and whether this computer gets it too. An option that is left out goes back to its default. These settings are for groups of the version of the socket, so send to an IPv4 group from a socket on `'0.0.0.0'`. On Windows `loopback` counts on the socket that receives.
- `ip.is_multicast()` of an [`IpAddr`](#ip-addresses) tells whether an address is a group.

### DNS queries.
The `dns` module asks DNS servers for the records that `net.resolve` does not give: the mail servers of a domain, its text records, services, aliases, name servers and the names of an address. It is like Node's `dns.resolveMx`, Go's `net.LookupMX` and Python's `dnspython`:
```cy
use dns

for dns.mx('gmail.com')! |m|:
    print('%{m.pref} %{m.host}')       --> 5 gmail-smtp-in.l.google.com
print(dns.txt('example.com')!)          -- {'v=spf1 -all', ...}
print(dns.reverse('8.8.8.8')!)          --> {'dns.google'}
```
- `dns.mx(name)` gives `dns.Mx{host, pref}` sorted by `pref`, and `dns.srv(name)` gives `dns.Srv{target, port, priority, weight}` sorted by `priority`, then by `weight` from high to low.
- `dns.txt(name)` joins the strings of each record, so a long SPF or DKIM record comes whole.
- `dns.cname(name)` gives the name that `name` is an alias of, or `none`. `dns.ns(name)` gives the name servers of a zone, and `dns.a(name)` and `dns.aaaa(name)` the addresses from DNS alone.
- `dns.reverse(ip)` gives the names of an address from its PTR records.
- `dns.query(name, .soa)` gives each record of the answer as a `dns.Record` with `name`, `kind`, `ttl` and `value` as `dig` writes it (`10 mail.example.com` for an MX). An alias gives its CNAME records too. `dns.query(name, 65)` asks for a type by its number, and the data of a type that the module does not know is `\# <length> <hex>`.

Names in answers have no final dot. A name is absolute, so the search domains of the system are not added, and a name of another script needs its `xn--` form. A name that does not exist is `error.HostNotFound`, while a name without records of the type gives an empty list. `error.ServerFailure`, `error.Refused`, `error.BadResponse` and `error.InvalidName` are the `dns.DnsError` cases.

The servers come from the `nameserver` lines of `/etc/resolv.conf`, or from the network settings on Windows (`dns.servers()` lists them). A `dns.Options` names others and sets the wait:
```cy
opts := dns.Options{servers: {'1.1.1.1', '[2606:4700:4700::1111]:53'}, timeout: time.seconds(2), attempts: 3}
print(dns.a('example.com', opts)!)
```
A query goes over UDP from a random port with a random id, and an answer from another address or with another id is dropped. An answer that does not fit is asked again over TCP, and `{tcp: true}` asks over TCP from the start. A server that fails or does not answer in `timeout` (for its UDP and TCP queries together) passes the query to the next one, `attempts` times around the list, and then the query ends in the last error, such as `error.TimedOut`.

### WebSocket clients.
The `websocket` module connects to a `ws://` or `wss://` server (RFC 6455), as Python's `websockets`, Go's `nhooyr.io/websocket` and the `WebSocket` of Node and Bun, without events. `ws.recv()` waits for the next message and gives `none` when the server closes, so a loop reads to the end:
```cy
use websocket

ws := websocket.connect('wss://echo.example.com/socket')!
ws.send('hello')!                  -- text; `ws.send(bytes)` is binary
while ws.recv()! |msg|:
    print('%{msg.kind} %{msg.text()}')
print(ws.close_code())             -- such as 1000
```
- `recv` answers the pings of the server and drops pongs. A message in pieces comes whole, up to `Options.max_message` bytes (16 MiB by default). A larger one closes the connection with code 1009 and gives `error.TooLarge`.
- `ws.close()` sends a close frame with code 1000, waits up to 2 seconds for that of the server, and closes the socket. `ws.close(code, reason)` takes 1000 or 3000 to 4999.
- `ws.set_timeout(t)` bounds the wait of `recv` with `error.TimedOut`, after which the connection stays usable, even in the middle of a message in pieces. `Options.timeout` bounds the connection and the handshake. A fiber waiting in `recv` holds the connection, so to send and receive in turn, bound `recv` and send between the calls.
- `Options.headers` and `Options.protocols` go with the request, and `ws.protocol()` tells the subprotocol that the server chose. `websocket.connect(url, opts, &&diag)` tells in `diag.msg` why a handshake failed, such as `The server answered 401 Unauthorized.`.

A server that breaks the protocol (a masked frame, a text message that is not UTF-8) closes the connection with code 1002 or 1007 and gives `error.Protocol`. A connection that ends without a close frame gives `error.Closed`, with `close_code()` 1006.

On the side of a server, `websocket.upgrade(req, handler)` answers a request of [`http_server`](#http-server) with 101 and gives the connection to `handler` as the same `WebSocket`, in the fiber of the connection:
```cy
use http_server
use net
use websocket

fn chat(ws &&websocket.WebSocket) -> !void:
    while ws.recv()! |msg|:
        ws.send('echo ' + msg.text())!

fn handle(req &http_server.Request) -> !http_server.Response:
    if req.path == '/chat':
        return websocket.upgrade(req, chat, {protocols: {'chat.v1'}})
    return http_server.text('not found', 404)
```
A request that is not a WebSocket request gets 400, and one of another version 426. The server does not mask its frames and closes on a client frame without a mask (1002). When the handler returns, the connection is closed with 1000; when it fails while the connection is open, with 1011, and the server logs the error. `UpgradeOptions.protocols` lists the subprotocols in order of preference, and `max_message` limits a message as for a client. `write_timeout` (30 s) bounds each `send`, so that a client that does not read cannot hold the handler. `recv` waits as long as it takes; a handler that should notice a client that vanished calls `set_timeout`.

A browser sends WebSocket requests to any site with the cookies of the user, so a page of another site could talk to the server as that user (cross-site WebSocket hijacking). `upgrade` answers 403 to a request whose `Origin` is not the host of its `Host` header; `UpgradeOptions.origins` lists the others that may connect, such as `{'https://app.example.com'}`, or `{'*'}` for any. A request without `Origin` does not come from a browser and is taken.

The handler runs on the server thread also in `serve_parallel`, so a panic in it ends the server. When the server stops, it closes each open WebSocket with 1001 (Going Away): a `recv` that waits returns `none` once the client answers, and a `send` after it is `error.Closed`, which ends the handler quietly. A handler that waits on something else is cancelled after `shutdown_timeout`.

### IP addresses.
`net.parse_ip(text)` reads an IPv4 address (`192.0.2.1`) or an IPv6 address (`2001:db8::1`, `::ffff:192.0.2.1`) into a `net.IpAddr`, as Go's `netip.ParseAddr` and Python's `ipaddress.ip_address`. A part with a leading zero (`01.2.3.4`), a zone (`fe80::1%eth0`) and anything else are `error.InvalidArgument`. `text()` and `str(ip)` write the address back in the short form of RFC 5952: lower case, with the longest run of zero groups as `::`.

Addresses compare with `<`, `<=`, `==` and the others. Every IPv4 address comes before every IPv6 one, so a list of them sorts in address order. `add(n)` steps `n` addresses on or back, and is `none` past the first or the last address:
```cy
use net

a := net.parse_ip('192.0.2.255')!
print(a.add(1).?)                              --> 192.0.3.0
print(net.parse_ip('2001:DB8:0:0:0:0:0:1')!)   --> 2001:db8::1
print(a < net.parse_ip('::1')!)                --> true
print(a.is_ipv4())                             --> true
```

`net.parse_prefix('10.0.0.0/8')` reads a network into a `net.Prefix`, and `ip.prefix(bits)` gives the network of an address. The bits past the prefix are cleared. `first()` and `last()` are the ends of the network, `contains(ip)` tells whether an address is in it, and `bits()` is the length of the prefix:
```cy
p := net.parse_prefix('2001:db8::/32')!
print(p.last())                                --> 2001:db8:ffff:ffff:ffff:ffff:ffff:ffff
print(p.contains(net.parse_ip('2001:db8:42::1')!))   --> true
print(net.parse_ip('192.0.2.77')!.prefix(24)!) --> 192.0.2.0/24
```

A table of ranges that is sorted by first address can be searched by halves. `examples/ip_country.cy` finds the country of an address this way, in the ranges that the regional internet registries publish. Their lines are `registry|cc|ipv4|start|count|...`, and for IPv6 they have the bits of a prefix instead of a count:
```cy
type Range:
    first   net.IpAddr
    last    net.IpAddr
    country str

-- The last range that starts at `ip` or before, if it ends at `ip` or after.
fn find(scope ranges &[]Range, ip net.IpAddr) -> scope ?&Range:
    lo, hi := 0, ranges.len()
    while lo < hi:
        mid := (lo + hi) / 2
        if ranges[mid].first <= ip:
            lo = mid + 1
        else:
            hi = mid
    if lo == 0 or ranges[lo - 1].last < ip:
        return none
    return &ranges[lo - 1]
```
A constant table of networks is read with `.unwrap()`, as Go's `netip.MustParsePrefix`. The text is known to be right, and a mistake in it is a panic at its first use. `net.resolve(name)` gives addresses as text, which `parse_ip` reads.

### HTTP requests.
The `http` module sends HTTP and HTTPS requests. `http.get(url)` returns an `http.Response` with the `status` code, the `reason` (`OK`), the `headers` by name in lower case, and the `body` as bytes. `text()` reads the body as UTF-8, and `header(name)` finds a header whatever its case:
```cy
use http
use time

res := http.get('https://example.com', {timeout: time.seconds(10)})!
print('%{res.status} %{res.reason}')               --> 200 OK
print(res.header('Content-Type') ?else '?')        --> text/html; charset=utf-8
print(res.text()!.len())
```

A response is a `Response` whatever its status, even 404 or 500. `res.ok()` tells a 2xx. Only a request that gets no answer is an error. It comes from `os.Error` (`HostNotFound`, `ConnectionRefused`, `TimedOut`, ...) or from `http.HttpError`, which has `InvalidUrl`, `TooManyRedirects` and these:
- `TlsFailed`: a certificate that is not trusted.
- `BadResponse`: a server that does not speak HTTP, or a body cut short.
- `ProxyFailed`: a proxy that refused the tunnel of an `https` request.

A URL with a space or a control character is `error.InvalidUrl`. An IPv6 address in brackets (`http://[::1]/`) is not supported yet.

`timeout` limits the whole request, from connecting to the end of the body. A body in gzip, deflate or zstd is unpacked.

Redirects to `http` and `https` URLs are followed up to `redirects` (10 by default). With `redirects=0` the 3xx comes back as it is, and so does the redirect of a request with a body. A 303 (except for a `HEAD`), and a 301 or 302 after a `POST`, go on with `GET`. The other methods are sent again as they are.

`Authorization`, `Proxy-Authorization` and `Cookie` go only to the scheme, host and port of the URL. After a redirect elsewhere they are left out, even after one from `http` to `https` on the same host. A `Host` header that you set is sent only to the server of the URL.

`res.url` is the URL that gave the response, where the redirects led. `res.redirects` has the redirects on the way. Each is an `http.Redirect` with the `url` that answered, its `status`, and the `location` it led to, which is the `url` of the next redirect, or `res.url` after the last. With `redirects=0`, and for a request with a body, the list is empty. The URL of a request without a path gets `/` (`http://github.com/`):
```cy
res := http.get('http://github.com')!
print('%{res.status} %{res.url}')              --> 200 https://github.com/
for res.redirects |r|:
    print('%{r.status} %{r.url} -> %{r.location}')
    --> 301 http://github.com/ -> https://github.com/
```
These URLs leave out a user and a password (`http://ada:secret@host/`). Bytes from 0x80 up that a server put in a `Location` are percent-encoded (`%C2%9B`), so the URLs hold no control characters. The rest of the URL, such as a query with a token, is as it was.

A `reason` with a control character is `error.BadResponse`. One with bytes from 0x80 up comes as it is, and `reason.escape()` shows it safely.

Requests wait on the network, so several go faster at once, each on its own thread of `spawn`. `spawn http.get(url)` returns a `Future[http.Error!http.Response]`, and `await` moves the response out.

`examples/site_checker.cy` checks a list of sites this way. It also times each request, so it spawns a function of its own that keeps what it needs in a record. A request that gets no answer becomes the record of its error:
```cy
type Check:
    url    str
    took   time.Duration
    status int        -- 0 when there was no answer
    reason str

fn check(url str, timeout time.Duration) -> Check:
    start := time.monotonic()
    res := http.get(url, {timeout: timeout}) !else |err|:
        return Check{url: url, took: time.monotonic() - start, status: 0, reason: str(err)}
    return Check{url: url, took: time.monotonic() - start, status: res.status, reason: res.reason}

var tasks []Future[Check] = {}
for urls |url|:
    tasks += spawn check(url, time.seconds(10))
for tasks |task|:
    c := task.await()
    print('%{c.status} %{c.took.millis()} ms %{c.url}')
```
The futures are awaited in the order of the list, so the lines come in that order whichever request ends first. To turn the errors of `http.Error` into words, use `switch err:` with `case error.TimedOut => 'timed out'`.

Without the timing, the futures can be those of `http.get` itself:
```cy
var tasks []Future[http.Error!http.Response] = {}
for urls |url|:
    tasks += spawn http.get(url)
for tasks |task|:
    res := task.await() !else |err|:
        print('--- %{err}')
        continue
    print('%{res.status} %{res.url}')
```

`http.request(method, url, opts)` sends another method, with `headers` and a `body`:
```cy
res := http.request('POST', 'https://httpbin.org/post', {
    headers: {'Content-Type': 'application/json'},
    body: '{"name": "cyber"}',
})!
```

`http.download(url, path, opts)` gets a large file without holding it in memory. The body goes to the file as it arrives, and `res.size` tells its bytes. Only the body of a 2xx response is written. Another status leaves the file alone and returns its body in `res.body`, as `get` does, so check `res.ok()`:
```cy
fn fetch_data() -> !int:
    res := http.download('https://example.com/data.zip', 'data.zip', {timeout: time.minutes(10)})!
    if !res.ok():
        eprint('%{res.status}: %{res.text()!}')
        return error.Failed
    return res.size
```
The body is written to a new file with a name of its own beside `data.zip`. That file replaces `data.zip` once it is whole. So a download that breaks off or runs out of time leaves `data.zip` as it was, and two downloads to one path do not mix their bytes. A process that is killed midway can leave a `.cyber-*.part` file behind. A body in `gzip` is unpacked as it is written, and a 204 writes no file.

`path` must be a regular file or not there yet. A directory is `error.IsADirectory`, and a device (`/dev/null`), a pipe or a symbolic link is `error.InvalidArgument`. Both errors come before the request is sent. A file that cannot be made is `error.NotFound` (no such directory), `error.PermissionDenied` or `error.NoSpace`.

A request goes through the HTTP proxy of the environment, as with curl, Python's `requests` and Go:
- `https_proxy` (or `HTTPS_PROXY`) is for `https` URLs.
- `http_proxy` is for `http` URLs.
- `all_proxy` (or `ALL_PROXY`) is for both.

`HTTP_PROXY` in capitals is not read, as in curl, because a CGI program finds the `Proxy` header of its request there. On Windows the names of the environment have no case, so `HTTP_PROXY` is `http_proxy`.

`no_proxy` (or `NO_PROXY`) lists the hosts to reach directly, split by commas. An entry is one of these, and any of them but `*` can have a `:port`:
- `*` for all hosts.
- A domain, for itself and the names under it (`corp.example` and `.corp.example` both take `git.corp.example`).
- An IPv4 address or block (`10.0.0.0/8`).

In `no_proxy` an address matches only an address or a block, not as the end of a name. A dot at the end of a name (`example.com.`) is left out. An entry with a port and no host (`:80`) is skipped.

`localhost` and the loopback addresses never go to the proxy of the environment, so a test server on `127.0.0.1` is reached as it is.

`proxy` in the options names a proxy for the request instead, which takes every host, even `localhost`. `proxy=''` sends the request without a proxy:
```cy
-- The proxy of the office, with a user: `@` and `:` in them are percent-encoded.
res := http.get('https://example.com', {proxy: 'http://me%40corp:pa%3Ass@proxy.corp:3128'})!
-- Without the proxy of the environment.
res2 := http.get('http://intranet.corp/', {proxy: ''})!
```
A proxy is `http://host:port`, or `host:port` for short. Its user and password go in `Proxy-Authorization` without their percent-encoding. A proxy with TLS (`https://`) or SOCKS (`socks5://`) is `error.Unsupported`, and one that does not parse is `error.InvalidArgument`.

An `http` request goes to the proxy as it is. Its answer is the `Response`, even a 407 or a 502 of the proxy. An `https` request asks the proxy for a `CONNECT` tunnel and makes its TLS with the server of the URL through it. A proxy that refuses the tunnel is `error.ProxyFailed` (407 when it wants a user, 403, 502). Each hop of a redirect picks its proxy again.

A proxy that is not there gives the errors of a server that is not there (`ConnectionRefused`, `HostNotFound`, `TimedOut`), so the error does not tell the proxy from the server.

WebAssembly has no HTTP.

### HTTP server.
The `http_server` module answers HTTP/1.1 requests. `http_server.serve(listener, handler, opts)` calls the handler with a `&Request` for each request, and sends the `Response` that it returns:
```cy
use http_server
use net

fn handle(req &http_server.Request) -> !http_server.Response:
    switch req.path:
        case '/health': return http_server.text('ok')
        case '/echo':   return http_server.text(req.text()!)
        else:           return http_server.text('not found', 404)

http_server.serve(net.listen('127.0.0.1', 8080)!, handle, {signals: {.interrupt, .terminate}})!
```
A `Request` has the `method`, the `path`, the `query` after the `?`, the `headers` by name in lower case, the `body` as bytes, and the `remote` address of the client (`req.remote.host`, `req.remote.port`). `header(name)` finds a header whatever its case, and `text()` reads the body as UTF-8. The path is not decoded. Split it at `/` first and decode the parts with `url.decode_component`, so that a `%2F` in a name does not become a separator. `url.parse_query(req.query)` reads the query.

These functions make a `Response`:
- `text(body, status)` and `json(value, status)`, where the status is 200 when it is left out. `json` encodes a value as `json.encode` does.
- `redirect(location, status)`, with 302 when the status is left out.
- For anything else, fill in the `status`, `headers` and `body` of a `Response` yourself. The server adds `Date`, `Content-Length` and `Connection`.

An error that the handler returns is written to stderr, and the client gets a 500 that does not name it. For an expected failure, return a response with its status. A response with a line break in a header is a 500 too, so a value from outside cannot add headers.

Each connection has a [fiber](#fibers) on the thread that called `serve`. While a handler waits for a socket, a request, a command or a timer, the other connections go on. So a handler can be a closure over state that all requests share, without a lock:
```cy
type Counter:
    n int = 0

fn count_hits(hits ^Counter) -> http_server.Handler:
    return fn(req &http_server.Request) -> !http_server.Response:
        hits.n += 1
        return http_server.text('%{hits.n}')
```
The other side of this is that a handler that computes for long keeps every connection waiting, and that a panic in a handler ends the server. `http_server.serve_parallel(listener, handler, opts)` runs the handler of each request on a [thread](#threads) of its own instead:
```cy
fn count_words(req &http_server.Request) -> !http_server.Response:
    var counts Map[str, int] = {}
    for req.text()!.split(' ') |word|:
        counts[word] = (counts.get(word) ?else 0) + 1
    return http_server.json(counts)

http_server.serve_parallel(net.listen('127.0.0.1', 8080)!, count_words, {signals: {.interrupt, .terminate}})!
```
The requests, the limits and the way to stop are the same, so a plain function that uses no managed global works with both:

| | `serve` | `serve_parallel` |
| --- | --- | --- |
| Handlers run | in turn, on the thread of the server | on threads, on all CPUs |
| Handler | a function or a closure | a function or a closure, whose captures each request gets a copy of |
| Shared state | a captured `^T`, without a lock | none: a change to a capture stays on its thread. Use a file or a database |
| A panic in a handler | ends the server | is a 500 for that request |
| Cost of a request | the call | a thread, and a copy of the request and the response |
| Use it for | gateways, caches, counters, handlers that wait | computing, converting, code that may panic |

A handler of `serve_parallel` that reads a managed `global`, such as a list of routes, panics, so its request gets a 500. Capture such a table in a closure instead. The thread of each request gets a copy of it, which the server makes before it reads the next request, so keep it small. A change to a capture stays on that thread, so a counter in a capture does not add up: count in `serve`. A capture that cannot be sent, such as a `^FutureResolver`, panics when `serve_parallel` starts. A `Map` is `NoCopy`, so capture it in a box:
```cy
routes := ^Map[str, str]{}
routes.*['/'] = 'home'
routes.*['/about'] = 'about us'

page := fn(req &http_server.Request) -> !http_server.Response:
    text := routes.get(req.path) ?else return http_server.text('not found', 404)
    return http_server.text(text)

http_server.serve_parallel(net.listen('127.0.0.1', 8080)!, page, {signals: {.interrupt, .terminate}})!
```
A text or a number can be a `const`. A `global` number is shared by all threads without a lock, so counting in it can lose a count ([globals and threads](#globals-and-threads)).

About as many handlers compute at a time as there are CPUs. The next ones wait for their turn, while handlers that wait for a socket or a timer do not count. A handler has no time limit, and one that never ends keeps its CPU. When that happens on every CPU, no request is answered any more. At most `max_requests` handlers run or wait for their turn, and the next request gets a 503.

A handler that is not done after `shutdown_timeout` loses its connection, and `serve_parallel` returns. The thread cannot be stopped before the program ends, and a handler that had no turn yet can still start.

In `serve`, a single heavy handler can also start its own thread. The other requests go on while it waits, and [`outcome`](#how-a-future-ended) turns a panic into a value:
```cy
-- Panics when the bytes are not an image.
fn shrink(image []byte) -> []byte:
    return image[0..image.len() / 2]

fn resize(req &http_server.Request) -> !http_server.Response:
    switch (spawn shrink(req.body)).outcome():
        case .done |image|:   return http_server.Response{body: image}
        case .panicked |msg|: return http_server.text('cannot read the image', 422)
        case .cancelled:      return http_server.text('stopped', 503)
```

The server runs until something stops it: one of the `signals`, or the end of the future `stop`. It then takes no new connections, closes those without a request, waits up to `shutdown_timeout` for the requests in progress, and `serve` returns. Handlers of `serve` that are still waiting after that are cancelled. A second signal in that time ends the program at once.

A handler stops the server through a `FutureResolver[void]`. Two requests can ask for it, and a second `complete()` panics, so ask `is_done()` first:
```cy
fn stoppable(stop ^FutureResolver[void]) -> http_server.Handler:
    return fn(req &http_server.Request) -> !http_server.Response:
        if req.path == '/quit':
            if !stop.is_done():
                stop.complete()
            return http_server.text('bye')
        return http_server.text('ok')

stop := ^FutureResolver.new(void)
http_server.serve(net.listen('127.0.0.1', 8080)!, stoppable(stop), {stop: stop.future()})!
```
When `stop` is the future of a `spawn`, a panic of that thread comes out of `serve`. When the fiber that runs `serve` is cancelled, the listener and the connections close.

The limits are on from the start. Set the options to change them:

| Option | Default | Past it |
| --- | --- | --- |
| `max_head_bytes` | 16 KiB | 431 |
| `max_body_bytes` | 1 MiB | 413 |
| `max_connections` | 1024 | the next ones wait to be accepted |
| `head_timeout` | 10 s | 408 |
| `body_timeout` | 30 s | 408 |
| `write_timeout` | 30 s without progress | the connection closes |
| `idle_timeout` | 75 s | the connection closes |
| `max_requests` | 256 (`serve_parallel` only) | 503 |
| `shutdown_timeout` | 10 s | the handlers are cancelled (`serve`) or left behind (`serve_parallel`) |

The server is meant for a trusted network, or to run behind a proxy that does TLS, such as nginx. Keep `idle_timeout` longer than that of the proxy (60 seconds in nginx), so that the proxy does not send a request on a connection that the server is closing. A request that two servers could read differently is refused with 400: two lengths, a length together with `Transfer-Encoding`, a space before the colon of a header, a `Host` that is not one. A chunked request body is a 501. nginx turns it into one with a length by default. There is no router.

Behind nginx, `req.remote` is the address of nginx. nginx tells the address of the client in a header that it sets, such as `X-Real-IP`. Trust that header only when the request came from nginx, since a client can send it too:
```cy
fn client_of(req &http_server.Request) -> str:
    if req.remote.host == '127.0.0.1':
        if req.header('X-Real-IP') |ip|:
            return ip
    return req.remote.host
```
One process uses one CPU with `serve`. To use more, run a process for each port and let nginx share the requests among them. A systemd template starts one for each port, and restarts one that ended:
```nginx
upstream api {
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
    keepalive 32;
}
server {
    listen 443 ssl;
    location / {
        proxy_pass http://api;
        proxy_http_version 1.1;
        proxy_set_header Connection "";
        proxy_set_header X-Real-IP $remote_addr;
    }
}
```
```ini
# /etc/systemd/system/api@.service, started with `systemctl enable --now api@8081 api@8082`
[Service]
ExecStart=/usr/local/bin/cyber /srv/api/main.cy -listen=127.0.0.1:%i
# DATABASE_URL=postgres://app:secret@127.0.0.1/tasks, in a file that only root reads
EnvironmentFile=/etc/api/env
Restart=always
MemoryMax=512M
```
A password in `ExecStart` shows in the list of processes, so give the URL of the database in the environment and read it with `os.get_env`. systemd stops a process with `SIGTERM`: `serve` with `{signals: {.interrupt, .terminate}}` finishes the requests in progress first, up to `shutdown_timeout`. nginx sends the request to the next server of the `upstream` when one does not answer. `examples/tasks_api.cy` is a JSON API over [PostgreSQL](#postgresql) made to run this way: a `pg.Pool` per process, JSON errors, `/health`.
The processes share nothing in memory. State that they must share, such as sessions, caches and counts, goes to a store such as [Redis](#redis): `examples/api_cache.cy` keeps a cache and a rate limit there.

`req.cookie(name)` reads a cookie that the client sent, and `req.cookies()` all of them. `res.set_cookie(cookie)` adds a `Set-Cookie` header for each cookie, which `headers` cannot do, since it is a map. A `Cookie` needs only `name` and `value`: it is for the whole site (`path: '/'`), hidden from scripts (`http_only`) and left out of most requests from other sites (`same_site: .lax`). `max_age` gives the seconds that it lasts, and `res.delete_cookie(name)` removes it. Give `secure: true` on HTTPS. A name that starts with `__Host-` keeps a session cookie from being set by a subdomain: it needs `secure`, `path: '/'` and no `domain`. A value with a space, `"`, `,`, `;` or `\`, and a `Set-Cookie` in `headers`, make the response an error of the handler (500), so encode such a value first. So do a path that does not start with `/`, a domain that is not a host name, and a `__Host-` or `__Secure-` cookie without what its prefix needs.

A form that changes something also needs a token against cross-site request forgery (CSRF): a page of another site can send the form, with the cookies of the user, but cannot read the token. `http_server.csrf_token(secret, session)` makes one, signed with `secret` and bound to the session. `csrf_verify(token, secret, session)` checks it, for 24 hours or the `max_age` given:
```cy
use http_server
use os
use random
use url

-- A key of 16 bytes or more that only the server knows.
fn secret() -> str:
    return os.get_env('CSRF_SECRET') ?else panic('Set CSRF_SECRET.')

fn form(req &http_server.Request) -> !http_server.Response:
    sid := req.cookie('sid') ?else random.uuid4()
    if req.method == 'POST':
        fields := url.parse_query(req.text()!)!
        if !http_server.csrf_verify(fields.get('csrf') ?else '', secret(), sid):
            return http_server.text('Forbidden', 403)
        return http_server.redirect('/done', 303)
    token := http_server.csrf_token(secret(), sid)
    res := http_server.text('<form method="post"><input type="hidden" name="csrf" value="%{token}">...</form>')
    res.headers['Content-Type'] = 'text/html; charset=utf-8'
    res.set_cookie({name: 'sid', value: sid, secure: true})
    return res
```

A handler that sends a file sets its type with `mime.from_path(path)`, which reads the extension: `text/html; charset=utf-8` for `index.html`, `image/png` for `logo.png`, and `application/octet-stream` for an extension that it does not know. Text that goes into HTML passes through `encoding.escape_html(s)`, which writes `& < > " '` as entities, so a name that a user typed cannot add markup:
```cy
use encoding
use http_server
use mime
use os

fn page(name str) -> http_server.Response:
    body := '<p>Hello, %{encoding.escape_html(name)}!</p>'
    var headers Map[str, str] = {}
    headers['Content-Type'] = mime.from_ext('html')
    return {headers: move headers, body: body.to_bytes()}

fn file(p str) -> !http_server.Response:
    var headers Map[str, str] = {}
    headers['Content-Type'] = mime.from_path(p)
    return {headers: move headers, body: os.read_file_bytes(p)!}
```
`escape_html` is for the text of an element and for an attribute value in quotes. It does not make text safe inside `<script>`, `<style>` or an attribute without quotes, and it does not check a URL in `href` (a `javascript:` URL stays one). A server that sends files that users uploaded also sends `X-Content-Type-Options: nosniff`.

#### Streamed responses and server-sent events.
A response with `stream` instead of `body` goes on after its head. The server writes the head, then calls the function in the fiber of the connection (also in `serve_parallel`), and each `write` goes out at once as a chunk (`Transfer-Encoding: chunked`; to HTTP/1.0 without a length, and the connection closes after it). `http_server.events(fn)` is such a response of server-sent events (`text/event-stream`), which a browser reads with `EventSource`:
```cy
use http_server
use net
use time

fn clock(w &&http_server.Stream) -> !void:
    -- Until the client leaves: a write fails then, and the error ends the function.
    while !w.stopping():
        w.event(http_server.Event{data: time.now().unix().fmt(), event: 'tick', id: '1'})!
        time.sleep(time.seconds(1))

fn handle(req &http_server.Request) -> !http_server.Response:
    if req.path == '/clock':
        return http_server.events(clock)
    return http_server.text('not found', 404)
```
- `w.event(data)` and `w.event(Event{data, event, id, retry})` write an event. Each line of `data` becomes a `data:` line. An `event` or `id` with a line break or a NUL is `error.InvalidArgument`, since it would begin another field. A client that connects again sends the last id in `Last-Event-ID`, which `req.header('last-event-id')` reads.
- `w.comment('')` writes a line that clients drop, to keep a proxy from closing an idle connection. `w.write(text)` writes raw bytes for other streamed bodies.
- The response is not cached, and `X-Accel-Buffering: no` keeps nginx from holding it back.
- A write that fails because the client left is not logged; another error of the function is. Either way the connection ends without the last chunk, so the client knows that the body was cut.
- A streamed connection counts in `max_connections`, and when the server stops it is cancelled after `shutdown_timeout`. `w.stopping()` tells a loop to end sooner.
- The function runs on the server thread also in `serve_parallel`, so a panic in it ends the server.

A fiber that waits for events from elsewhere waits on a `Future` or in `time.sleep`; handlers share memory in `serve`, so a `^T` that other handlers change is how they reach it.

`Response.takeover` is lower: with the status 101 and an `Upgrade` header, a function gets the connection after the head, with the bytes that came after the request, and the server leaves the connection to it. Its third parameter, an `http_server.Takeover`, says when the server stops: `stopping()`, and `on_stop(fn)`, which the server calls in a fiber of its own then, so the function can end the connection cleanly. An HTTP/1.0 request gets 400 instead. [`websocket.upgrade`](#websocket-clients) answers a WebSocket request this way.

### Base64 and hex.
The `encoding` module writes bytes as text and reads them back. It has base64 of RFC 4648 and hex, as Python's `base64` and `bytes.hex`, Go's `encoding/base64` and `encoding/hex`, and JavaScript's `Uint8Array.toBase64` and `toHex`. Encoding takes a `str` or bytes (`[]byte`, `[&]byte`, `[&const]byte`) and gives a `str`. Decoding gives `[]byte`, and `str.from_utf8` reads them as text:
```cy
use encoding

print(encoding.base64_encode('user:secret'))       --> dXNlcjpzZWNyZXQ=
bytes := encoding.base64_decode('aGVsbG8=')!
print(str.from_utf8(bytes)!)                        --> hello
print(encoding.hex_encode([]byte{0xca, 0xfe}))      --> cafe
print(encoding.hex_decode('CA FE')!.len())          --> 2
```
`{url: true}` uses the URL-safe alphabet (`-` and `_` for `+` and `/`). `{pad: false}` leaves off the `=` at the end, as a JWT or a token in a URL has them. `hex_encode(data, {upper: true})` writes `A` to `F`, and `hex_decode` reads either case:
```cy
use random
use json

token := encoding.base64_encode(random.secure_bytes(16), {url: true, pad: false})   -- 22 characters
-- The claims of a JSON web token, `header.claims.signature`, without checking its signature.
parts := jwt.split('.')
claims := json.parse(str.from_utf8(encoding.base64_decode(parts[1], {url: true})!)!)!
```
Decoding takes the text with or without the padding, and skips ASCII white space: space, tab, the line breaks `\n` and `\r`, and `\v` and `\f`. So base64 broken into lines (PEM, MIME) and hex with spaces between the bytes (`xxd -p`) decode as they are.

The errors of decoding are `encoding.Error`:
- `InvalidCharacter`: a character of neither the alphabet nor white space, such as `+` in URL-safe base64.
- `InvalidLength`: base64 that ends with one character of a group, or a hex digit without its pair, including one before white space.
- `InvalidPadding`: `=` that does not fill the last group, or that is followed by more than white space.

The bits that the last character has past the last byte are not checked, as in Go, Python and JavaScript.

### Hashes.
The `hash` module computes cryptographic hashes and HMAC. It has SHA-2 (`.sha224`, `.sha256`, `.sha384`, `.sha512`), SHA-3 (`.sha3_256`, `.sha3_512`) and BLAKE3. It also has MD5 and SHA-1, for the checksums that others still publish. Both are broken for signatures.

`hash.sha256(data)`, `sha512`, `blake3`, `sha1`, `md5` and `hash.digest(.sha384, data)` take a `str` or bytes and return a `hash.Digest`. Its `hex()` and `print` are lower-case hex, as `sha256sum` prints it, and its `bytes` are the raw value. `hash.file(alg, path)` reads a file in blocks of 64 KiB, so a file larger than memory hashes too:
```cy
use hash

print(hash.sha256('abc'))    --> ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad

-- Check a download against the checksum next to it, `<hex>  <name>`.
expected := os.read_file('app.tar.gz.sha256')!.split_once(' ').?.before
if !hash.file(.sha256, 'app.tar.gz')!.matches(expected):
    eprint('Checksum mismatch.')
    os.exit(1)
```
A `hash.Hasher(alg)` hashes data that comes in parts. Call `update` with each part, then `finish` for the digest of all of them, as with Python's `hashlib.sha256().update()` and Go's `hash.Hash`:
```cy
h := hash.Hasher(.blake3)
for os.read_dir(dir)! |e|:
    h.update(e.name)
    h.update(os.read_file_bytes(dir + '/' + e.name)!)
print(h.finish())
```
A `Hasher` is `NoCopy`, since a copy would share its state. `h.clone()` makes a hasher that goes on from the same point, for the digests of a common start with different ends.

A `Digest` holds a slice, which cannot be a `Map` key: key a map with `d.hex()`. Name a local `digest` or `sum` rather than `hash`, which hides the module.

`hash.hmac(alg, key, msg)` signs a message with a key (RFC 2104), as a webhook or an API signs its requests. Check a signature that came with a request with `digest.matches(hex_text)` or `hash.equal(&a, &b)`. They compare in a time that does not depend on where the values differ, so an attacker cannot find a valid signature byte by byte. A comparison with `==` would allow that.

`matches` takes hex of either case, with or without white space between the bytes. Text that is not hex matches nothing. `hash.equal(a, b)` also compares two byte slices, for a signature in base64:
```cy
fn verified(secret str, body str, signature str) -> bool:
    return hash.hmac(.sha256, secret, body).matches(signature.strip_prefix('sha256=') ?else '')
```
`hmac` with `.blake3` panics: BLAKE3 has a keyed mode of its own.

`hash.pbkdf2(alg, password, salt, rounds, length)` derives a key of `length` bytes by PBKDF2 (RFC 8018) with HMAC over `alg`. It is the key of a SCRAM login, such as the one of PostgreSQL, and it can store a password where a system needs PBKDF2: OWASP suggests 600000 rounds of `.sha256`. The password and the salt are `str` or bytes. Check a login against a stored key with `matches` or `hash.equal`:
```cy
key := hash.pbkdf2(.sha256, password, salt, 600000, 32)
ok := key.matches(stored_hex)          -- or hash.equal(key.bytes, stored_bytes)
```
`pbkdf2` panics with `.blake3`, and with a count of rounds or a length outside 1 to 4294967295. For a password to store, prefer `crypto.password_hash`, which uses argon2id (see the next section).

### Encryption and passwords.
The `crypto` module holds what keeps a secret: encryption, signatures, password hashes and key derivation. Checksums, HMAC and PBKDF2 stay in `hash`. The kernels are those of Zig's `std.crypto`.

`crypto.seal(key, plain)` encrypts and authenticates a `str` or bytes with XChaCha20-Poly1305 and a random nonce of 24 bytes, and returns the nonce, the ciphertext and a tag of 16 bytes. `crypto.open(key, sealed)` checks and decrypts it. It gives `error.Auth` when the value was changed, was sealed with another key or is too short. A key is 32 bytes; `crypto.new_key()` makes one from the secure source of the system:
```cy
use crypto

key := crypto.new_key()
sealed := crypto.seal(key, 'card 4111')
print(str(crypto.open(key, sealed)!))    --> card 4111
```
A third argument is associated data: it is authenticated but not encrypted, and `open` needs the same one. Give it the context of the value, such as the id of the row that holds it, so that a sealed value copied to another row does not open:
```cy
key := crypto.new_key()
sealed := crypto.seal(key, 'card 4111', 'user:42')
plain := crypto.open(key, sealed, 'user:42')!
```
`crypto.seal(cipher, key, plain, ad)` and `crypto.open(cipher, key, sealed, ad)` take a `crypto.Cipher`: `.xchacha20_poly1305`, `.chacha20_poly1305` or `.aes256_gcm`. The last two have nonces of 12 bytes, for which random nonces may repeat after about 4 billion values with one key. `crypto.encrypt(cipher, key, nonce, plain, ad)` and `crypto.decrypt` take a nonce from the caller, for a protocol that fixes it. A nonce must never repeat with the same key. A key or a nonce of the wrong length panics.

`crypto.password_hash(password)` hashes a password for storage with argon2id, the choice of OWASP, and a random salt. The result is a PHC string that holds the algorithm, the costs, the salt and the hash. `crypto.password_verify(stored, password)` checks a login against it and compares in constant time:
```cy
stored := crypto.password_hash('hunter2')
print(stored.starts_with('$argon2id$v=19$m=19456,t=2,p=1$'))   --> true
print(crypto.password_verify(stored, 'hunter2')!)             --> true
print(crypto.password_verify(stored, 'hunter3')!)             --> false
```
A `crypto.PasswordOptions` changes the costs or the algorithm: `{memory: 65536, passes: 3}` for argon2id, `{alg: .bcrypt, rounds_log: 12}` or `{alg: .scrypt, ln: 17, r: 8}`. bcrypt reads only 72 bytes of a password, so a longer password panics. `password_verify` also reads the strings of other systems: argon2id, argon2i and argon2d of version 19, bcrypt (`$2a$`, `$2b$`, `$2y$`) and scrypt in PHC form. It gives `error.Format` for a string it cannot read and for one that asks for more than 1 GiB of memory or for costs above the limits of `PasswordOptions`, so a stored string cannot make a login take more than a few seconds. The stored string is the first argument, as in Go's `bcrypt.CompareHashAndPassword`.

`crypto.generate(alg)` makes a `crypto.KeyPair` for `.ed25519` or `.ecdsa_p256` (ECDSA with SHA-256, the `ES256` of JWT). `pair.sign(msg)` returns a signature of 64 bytes, and `crypto.verify(alg, public, msg, sig)` checks one. `pair.secret` is 32 bytes to keep; `crypto.key_pair(alg, secret)!` makes the pair again. The public key is 32 bytes for Ed25519 and 65 bytes of uncompressed SEC1 for ECDSA, and an ECDSA signature is `r` and then `s` with the low `s`, as JWS writes it. Others can turn an ECDSA signature into another valid one, so do not use the bytes of a signature as an id:
```cy
pair := crypto.generate(.ed25519)
sig := pair.sign('release 1.2')
print(crypto.verify(.ed25519, pair.public, 'release 1.2', sig))   --> true
```
`crypto.hkdf(alg, ikm, salt, info, length)` derives keys from a key by HKDF (RFC 5869) over `.sha256`, `.sha384` or `.sha512`. `info` names what a key is for, so one master key gives a different key for each use. It is not for passwords: `crypto.password_key(password, salt)` turns a password into a key for `seal` with argon2id and the costs of `password_hash`. The salt is 16 random bytes kept next to what the key seals, and the same password and salt give the same key. Do not reuse the salt of a stored `password_hash`: the key would be the hash in it:
```cy
use crypto
use random

salt := random.secure_bytes(16)
box := crypto.seal(crypto.password_key('correct horse', salt), 'the plan')
print(str(crypto.open(crypto.password_key('correct horse', salt), box)!))   --> the plan
```
`crypto.needs_rehash(stored, opts)!` tells whether a stored hash has another algorithm or other costs than `opts`, as after the costs were raised: after a login that `password_verify` accepted, store `password_hash(password, opts)` in its place.

### URLs.
The `url` module reads a URL of RFC 3986 into a `url.Url` and writes one back, as Python's `urllib.parse`, Go's `net/url` and JavaScript's `URL`. The parts keep the percent-encoding of the text, and a part that is not there is `none`. So `text()` (and `print`) gives the same text back:
```cy
use url

u := url.parse('https://user@example.com:8080/docs/a%20b?q=cyber+lang#top')!
print(u.host.?)                       --> example.com
print(u.port.?)                       --> 8080
print(u.path)                         --> /docs/a%20b
print(url.decode_component(u.path)!)  --> /docs/a b
print(u.params()!.get('q').?)         --> cyber lang
```
`port_or_default()` gives the port of the scheme when the URL has none (443 for `https`).

A reference without a scheme or a host (`/a`, `../b`, `?page=2`) parses too. `base.join(ref)` follows it from `base` as a browser follows a link, and removes `.` and `..` segments (RFC 3986, section 5.2). A relative base keeps the result relative: `url.parse('a/b')!.join('../c')!` is `c`. A crawler resolves the links of a page this way:
```cy
page := url.parse('https://example.com/docs/guide/intro.html')!
for {'setup.html', '../api/', '/', '//cdn.example.com/x.js', '#top'} |href|:
    print(page.join(href)!)
-- https://example.com/docs/guide/setup.html
-- https://example.com/docs/api/
-- https://example.com/
-- https://cdn.example.com/x.js
-- https://example.com/docs/guide/intro.html#top
```
A `url.Query` holds the name and value pairs of a query string in their order, as `URLSearchParams`. `get` gives the first value of a name, `get_all` gives all of them, and `add`, `set` and `remove` change the query. `text()` encodes it as an HTML form does: a space is `+`, and a byte outside `A-Z a-z 0-9 - . _ ~` is `%XX`. A `url.Url` literal puts a URL together:
```cy
var q url.Query = {}
q.add('q', 'rock & roll')
q.add('page', '2')
link := url.Url{scheme: 'https', host: 'example.com', path: '/search', query: q.text()}
print(link)                           --> https://example.com/search?q=rock+%26+roll&page=2
```
`url.encode_component(s)` encodes one part of a URL, such as a segment of a path, with `%20` for a space (JavaScript's `encodeURIComponent`). `url.decode_component(s)` reads `%XX` back.

The errors are `url.Error`:
- `InvalidCharacter`: a control character or a space anywhere, or a byte that a host cannot have. A host with `:` needs brackets (`[::1]`), and `[]` or an IPvFuture `[v1.x]` is an `InvalidCharacter`.
- `InvalidScheme`: `1a:b` or `:x`.
- `InvalidPort`.
- `InvalidEscape`: `%` without two hex digits, or bytes that are not UTF-8.

`parse` does not check what a scheme needs: `https:x` has no host, and the `http` module checks that when it is asked to get the URL.

`text()` keeps a path from being read back as more than a path. Without a host, a path that starts with `//` gets `/.` before it, and a path whose first segment has a `:` gets `./`.

### JSON and TOON.
The `json` module parses and writes JSON (RFC 8259). The `toon` module encodes and decodes [TOON](https://github.com/toon-format/spec) (spec v4.4), a line-based form of the same data that takes fewer tokens in an LLM prompt. Both use `json.Value`:
```cy
use json
use toon

v := json.parse('{"users": [{"id": 1, "name": "Ada"}, {"id": 2, "name": "Bob"}]}')!
print(v['users'][1]['name'].as_str().?)   --> Bob
print(json.stringify(v))                  --> {"users":[{"id":1,"name":"Ada"},{"id":2,"name":"Bob"}]}
print(toon.encode(v)!)
--> users[2]{id,name}:
-->   1,Ada
-->   2,Bob
print(json.stringify(toon.decode('tags[2]: a,b')!))   --> {"tags":["a","b"]}
```

`json.Value` is a choice: `null`, `bool`, `int`, `float`, `number`, `str`, `array` (`[]Value`) and `object` (`json.Object`). A number in the text parses as one of three cases:
- A number without a fraction or an exponent that fits `int` parses as `int`.
- An integer beyond `int` or a number beyond the `float` range parses as `number`, which keeps its JSON text without loss.
- Any other number parses as `float`.

`json.parse(src, json.ParseOptions{exact: true})` also keeps every number with a fraction or an exponent as `number`:
```cy
v := json.parse('[9223372036854775808, 0.1000000000000000055511151231257827]')!
print(json.stringify(v))            --> [9223372036854775808,0.1]
print(v[0].kind())                  --> number
x := json.parse('[0.1000000000000000055511151231257827, 1.50]', json.ParseOptions{exact: true})!
print(json.stringify(x))            --> [0.1000000000000000055511151231257827,1.50]
print(x[1].number_text().?)         --> 1.5
```
`number_text()` returns any number in one form: `1.50` and `1.5` give `1.5`, and `1e2` gives `100`. `json.fmt_number(text)` does the same for a token. `json.stringify` writes a `number` as it is, so its text must match the JSON number grammar.

An object keeps its keys in insertion order. A duplicate key keeps its first position and takes the last value.

- Read: `v['key']` and `v[idx]` return `Value.null` when the member is missing. `get(key)` and `at(idx)` return an option. `as_bool`, `as_int`, `as_float`, `as_str`, `as_array` and `as_object` return an option of the payload. `as_float` also converts an `int` and a `number`, and is `none` beyond the `float` range. `kind()` returns the JSON type name.
- Compare: `a.eq(b)` compares by the JSON model, where `1` equals `1.0` and key order does not matter. A `number` compares by `number_text()`. `==` compares the case and payload as for any choice, so `1 == 1.0` is false. It compares the elements of an `array` in order and the entries of an `object` in order, so key order matters. An option can be tested with `== none`.
- Build: `json.Object` has `set`, `get`, `remove`, `contains`, `keys` and `len`. `json.object` and `json.array` make values from lists.
- Write: `json.stringify(v)` is compact and `json.stringify(v, 2)` puts each element on its own line. NaN and infinities become `null`. A float uses the shortest digits that read back as the same value, without a trailing `.0`. It has an exponent below `1e-6` or from `1e21` (`1e+21`).
- Convert: `json.encode(x)` and `json.from(x)` take a Cyber value: numbers, `bool`, `str`, slices, structs (fields in order), optionals (`none` is `null`), enums (the case name), choices (`{"case": payload}`) and `Map` with `str` keys (sorted). An `r64` from 2^63, which does not fit `int`, becomes a `number` with its unsigned digits (`18446744073709551615`). Pass a borrow for a value that cannot be copied: `json.encode(&map)`.

`json.to(T, v)` converts a `Value` back to a Cyber type, and `json.decode(T, src)` parses and converts in one step. `to` takes the same types as `from`, except `Array` and fixed size arrays. It converts by these rules:
- A struct field must be present unless it has a default value or is an optional. A missing member takes the default value (`port int = 8080`), or is `none` for an optional.
- Members that are not fields are ignored.
- An integer type takes a whole float such as `3e2`, and a float type takes an integer.
- `str` takes any number as its text, so a large ID can be read whole whatever its size.

These rules are lenient, for JSON that others wrote. For the body of a request, where a value of the wrong kind is the client's mistake, pass `json.DecodeOptions` (as Go's `DisallowUnknownFields`, serde's `deny_unknown_fields` and pydantic's strict mode do):
```cy
type NewTask:
    title str
    count int = 1

opts := json.DecodeOptions{strict: true, ignore_unknown: false}
var diag json.Diag = {}
_ = json.decode(NewTask, '{"title": 5}', opts, &&diag)           -- error.Type at `$.title`
_ = json.decode(NewTask, '{"title": "a", "count": 2.0}', opts)   -- error.Type
_ = json.decode(NewTask, '{"title": "a", "title": "b"}', opts)   -- error.Syntax
_ = json.decode(NewTask, '{"title": "a", "id": 9}', opts)        -- error.UnknownField at `$.id`
```
- `strict` refuses a number for a `str`, a number written with a fraction or an exponent (`2.0`, `1e2`) for an integer, and in `decode` an object with a key that it has twice: two programs could read `{"a": 1, "a": 2}` differently. An integer for a float still converts. `json.parse(src, {unique_keys: true})` refuses the twice keys alone.
- `ignore_unknown: false` refuses a member that is not a field of the struct, at its path, so a misspelled member is not silently lost. It is checked before the fields: an object with an unknown member and a missing field is `error.UnknownField`.
- `json.to(T, v, opts)` takes the same options.

On failure a `json.Diag` tells where through `path`, and `to` returns a name of `json.ConvertError`:
- `error.Type`: another kind of value or an unknown case name.
- `error.MissingField`.
- `error.UnknownField`, with `ignore_unknown: false`.
- `error.Overflow`: a number out of the type's range, such as `1e39` for `f32`. A number too small for `f32` becomes 0 instead.

A settings file in JSONC, as VS Code and `tsconfig.json` write them, has comments and a `,` after the last element. `comments` and `trailing_commas` of `ParseOptions` and `DecodeOptions` allow them, each on its own:
```cy
type Settings:
    name  str
    ports []int
text := '{\n  // the service\n  "name": "api",\n  "ports": [80, 443,], /* TLS */\n}'
cfg := json.decode(Settings, text, {comments: true, trailing_commas: true})!
```
Without them a comment is 'Expected a value, found `/`. JSON has no comments; `ParseOptions{comments: true}` skips them.' and a `,` at the end names `trailing_commas`. A `/*` without its `*/` is `error.Syntax`.

JSON Lines (`.jsonl`, NDJSON) has a value on each line, as logs and data exports write them. `json.parse_lines(text)` returns a `[]Value` and `json.decode_lines(T, text)` a `[]T`. Blank lines are skipped, and `diag.line` is the line in the text, also when a record does not convert:
```cy
type Event:
    id   int
    kind str
events := json.decode_lines(Event, '{"id": 1, "kind": "start"}\n{"id": 2, "kind": "stop"}\n')!
print(events.len())   --> 2
```
For a file too large to hold, read it a line at a time with `io.Scanner` and `json.parse` each line. `next_line(limit)` cuts a line that has no end:
```cy
type Event:
    id   int
    kind str

file := os.open_file('events.jsonl', .read)!
scanner := io.Scanner(&file)
line_no := 0
while scanner.next_line(1024 * 1024)! |line|:
    line_no += 1
    text := str(line)
    if text.trim().len() == 0:
        continue
    var diag json.Diag = {}
    ev := json.decode(Event, text, {}, &&diag) !else |err|:
        panic('events.jsonl:%{line_no}: %{diag.msg}')
    print(ev.kind)
```

`decode` returns `json.Error`, the names of both `json.ParseError` and `json.ConvertError`:
```cy
type User:
    id    int
    name  str
    email ?str

u := json.decode(User, '{"id": 7, "name": "Ada"}')!
print(u.name)       --> Ada

var diag json.Diag = {}
try:
    _ = json.decode([]User, '[{"id": 1, "name": 2}]', &&diag)!
else |err|:
    print('%{err} %{diag.path}: %{diag.msg}')
--> error.Type $[0].name: Expected a string, found number.
```

Parsing returns `json.ParseError`: `error.Syntax` for malformed text and `error.Unicode` for text that is not UTF-8. Arrays and objects can nest 256 levels. A `json.Diag` passed to `parse` tells where and why parsing failed:
```cy
var diag json.Diag = {}
try:
    v := json.parse('{"a": tru}', &&diag)!
    print(v)
else |err|:
    print('%{err} at %{diag.line}:%{diag.col}: %{diag.msg}')
--> error.Syntax at 1:7: Expected a value, found `t`.
```

The [error sets](#error-set-type) are closed, so a `switch` over them needs no `else` and a function that declares a set can pass them on with `!`:
```cy
type LoadError = json.Error || ConfigError

type ConfigError error:
    case BadPort

fn port(src str) -> LoadError!int:
    p := json.decode(int, src)!
    if p < 1 or p > 65535:
        return error.BadPort
    return p

fn check(src str) -> str:
    _ = json.parse(src) !else |err|:
        switch err:
            case .Syntax: return 'not JSON'
            case .Unicode: return 'not UTF-8'
    return 'ok'

print(port('8080')!)        --> 8080
print(port('0').unwrap_error()) --> error.BadPort
print(check('[1,'))         --> not JSON
```

`toon.encode(v)` follows the spec's forms:
- `key: value`, with nested objects by indentation.
- Inline primitive arrays (`tags[2]: a,b`).
- A table for an array of uniform objects (`users[2]{id,name}:`).
- A keyed table for an object whose values are uniform objects (`env[2:]{region}:`).
- `- ` items otherwise.

`toon.EncodeOptions` sets `indent` (2 by default) and `delim` (`.comma`, `.tab` or `.pipe`). `toon.encode(v)` returns `toon.EncodeError`: `error.Unicode` for a string that is not UTF-8 and `error.Range` for an `indent` below 1.

`toon.decode(src)` checks declared lengths, table widths, indentation and duplicate keys. `toon.DecodeOptions{strict: false}` applies the spec's non-strict recoveries. Decoding returns `toon.Error`:
- `error.Syntax` with a `json.Diag` (line and column).
- `error.Unicode` for text that is not UTF-8.
- `error.Range` when `indent` in `toon.DecodeOptions` is below 1.

An unquoted token that matches the JSON number grammar is a number. `true`, `false` and `null` have their JSON meaning, and others are strings (`05` stays `"05"`). Numbers decode as `json.parse` reads them, and `toon.DecodeOptions{exact: true}` keeps them as text like `json.ParseOptions`. A `number` encodes in the canonical form of `json.fmt_number`.

`toon.from_json(src)` and `toon.to_json(src)` convert text directly. `toon.from_json` and `toon.to_json` return `toon.Error` too, so the names match those of `json.parse`.

The implementation passes the spec's 564 conformance fixtures (`src/test/assets/toon-spec`).

### CSV.
The `csv` module reads and writes CSV (RFC 4180), as Python's `csv`, Go's `encoding/csv` and Rust's `csv` crate. `csv.parse(text)` gives the rows as `[][]str`, and `csv.format(rows)` writes them back. A field in `"` can hold the separator, a line break and `""` for a `"`:
```cy
use csv

rows := csv.parse('name,note\nAda,"likes ""tea"", math"\n')!
print(rows[1][1])                  --> likes "tea", math
print(csv.format_row({'a', 'b,c'}))  --> a,"b,c"
```
`csv.decode(T, text)` reads the rows into records of a struct by the names of the header row, and `csv.encode(records)` writes them with the header, as `json.decode` and `json.from` do for JSON. A field reads `str`, `bool` (`true`, `false`, `1`, `0`), an integer, a float, an enum (its case name) or an optional of those. An empty cell is `none` for an optional and the default value for a field with one. A column that no field names is skipped:
```cy
type City:
    name       str
    population int
    area       ?float

cities := csv.decode(City, 'name,population,area\nSeoul,9411000,605.2\nBusan,3329000,\n')!
print(cities[1].area)              --> none
print(csv.encode(cities))
--> name,population,area
--> Seoul,9411000,605.2
--> Busan,3329000,
```
To turn rows whose columns are not known before into JSON, put each row into a `json.Object`, which keeps the order of the columns. CSV has only text. A cell is safe to read as a number when `json.stringify` writes the same text back, so that `007` and `1.50` stay text (`examples/table_convert.cy`):
```cy
use csv
use json

fn cell_value(text str) -> json.Value:
    if text == '':
        return .null
    v := json.parse(text) !else return .str(text)
    switch v:
        case .bool, .int, .float, .number: return if (json.stringify(v) == text) v else .str(text)
        else: return .str(text)

lines := csv.parse('id,zip,area\n1,007,2.5\n')!
row := json.Object{}
for lines[1] |i, cell|:
    row.set(lines[0][i], cell_value(cell))
print(json.stringify(.object(row)))    --> {"id":1,"zip":"007","area":2.5}
```
To join two tables, put the rows of one into a `Map` from the key to the places of its rows. Each row of the other then finds its matches at once, instead of going through the whole table. To group by several columns, make one key of them with `csv.format_row`. It does not mix up `a,b` and `c` with `a` and `b,c` (`examples/table_join.cy`):
```cy
use csv

orders := csv.parse('1,c1\n2,c2\n3,c1\n')!
names := csv.parse('c1,Ada\nc2,Grace\n')!

by_id := Map[str, []int]{}
for names |i, row|:
    by_id.get_or_put(row[0], {}).append(i)
for orders |row|:
    for by_id.get(row[1]) ?else {} |i|:
        print('%{row[0]} %{names[i][1]}')
--> 1 Ada
--> 2 Grace
--> 3 Ada
```
- Lines end with `\n`, `\r\n` or `\r`. A blank line is skipped, a UTF-8 byte order mark at the start is dropped, and a `"` inside a field that does not start with one is plain text. The rows of `parse` can have different numbers of fields.
- `csv.Options` changes the format:
  - `sep` (`';'`, `'\t'` for TSV) and `quote` set the separator and the quote.
  - A line that starts with `comment` is skipped.
  - With `trim`, spaces around a field are dropped when reading, and a field that has them is quoted when writing.
  - With `crlf`, lines end with `\r\n` when writing. The default is `\n`.
  - With `keep_blank`, a blank line is a row of one empty field (`{''}`) when reading, so a table of one column keeps
    its empty cells. `format` writes such a row as `""`. `decode` reads the same rows, so a blank line in a table of
    more columns is a `FieldCount` error.
- The separator, quote and comment are ASCII bytes that differ and are not line breaks. Other `Options` panic.
- `csv.format_row(fields)` writes one line without its line break, for a file written row by row.
- `csv.parse_rows(text)` gives a `[]csv.Row`, each with the `line` where the row starts and its `fields`, for messages
  that point into the file. A field with a line break, a skipped blank line or a comment makes the line differ from the
  row number:
  ```cy
  for csv.parse_rows('name\n"Ada\nL."\n\nBob\n')! |row|:
      print('%{row.line}: %{row.fields[0]}')
  --> 1: name
  --> 2: Ada
  --> L.
  --> 5: Bob
  ```
- A `csv.Diag` tells the line, the column and why of an error: `csv.parse(text, &&diag)`. The errors are `csv.Error`:
  - `Syntax`: a quoted field that does not end, or text after its closing `"`. With `strict`, also a field's name twice in the header.
  - `FieldCount`, for `decode`: a row with another number of fields than the header.
  - `MissingField`, for `decode`: no column for a field without a default value or an optional type.
  - `Type`, for `decode`: a cell that does not convert. The cell is in `diag.msg` when it is at most 64 bytes and has no control byte or backtick.
  - `UnknownField`, for `decode` with `ignore_unknown: false`: a column of the header that no field names.
- `csv.decode(T, text, {strict: true, ignore_unknown: false}, &&diag)` reads strictly, as `json.decode` does, for a file from somewhere else. `strict`: a bool is `true` or `false` (not `1` or `TRUE`), and a cell of another type than `str` or `?str` has no spaces around it (`trim: true` drops them before, but not those inside quotes). A field's name twice in the header is then `error.Syntax`; two columns that no field reads may share a name. `ignore_unknown: false` refuses a column that no field names with `error.UnknownField`, before the rows and before a missing column; `diag.msg` tells its place and `diag.column` its name, or `''` for a name that is empty, long or has a control byte. Numbers still read as `int.parse` and `float.parse` do, so `+1`, `007` and `inf` pass.

### TOML.
The `toml` module reads and writes TOML 1.1 documents, the format of configuration files such as `Cargo.toml` and `pyproject.toml` (Python's `tomllib`, Rust's `toml` crate, Go's `BurntSushi/toml`). It has the shape of `json`. `toml.decode(T, text)` reads a document into a struct, and `toml.parse(text)` gives a `toml.Table` to look into. `toml.encode(x)` writes a struct, a `Map` or a `Table` as a document:
```cy
use os
use toml

type Server:
    host str
    port int = 8080
    tls  ?bool

type Config:
    title   str
    servers []Server

text := '''
title = "demo"

[[servers]]
host = "a.example"
tls = true

[[servers]]
host = "b.example"
prot = 22
'''
var diag toml.Diag = {}
cfg := toml.decode(Config, text, &&diag)!
print(cfg.servers[1].port)         --> 8080
print(diag.unknown)                --> {'$.servers[1].prot'}
print(toml.encode(&cfg)!)
--> title = "demo"
-->
--> [[servers]]
--> host = "a.example"
--> port = 8080
--> tls = true
-->
--> [[servers]]
--> host = "b.example"
--> port = 8080
```
- A field reads what `json.decode` reads. A key that is missing takes the field's default value, or `none` for an optional. A key that no field takes is left out and listed in `diag.unknown`, so that a script can refuse a misspelled setting: `if diag.unknown.len() > 0`. `toml.decode(T, src, {ignore_unknown: false}, &&diag)` does that itself: once everything else converted, it is `error.UnknownField` with the first of `diag.unknown` in `diag.path`. `diag.unknown` lists the keys of a table before those of the tables inside it, and is filled for the tables seen so far also when a field fails, so a misspelled required key shows next to its `error.MissingField`. TOML needs no `strict` as `json` has: a string is never a number, a float never an integer, and a key that comes twice is a syntax error. An integer still converts to a float, rounded when it has more digits than the float holds (`9007199254740993` reads as `9007199254740992.0`).
- An offset date and time (`2026-12-08T09:30:00+09:00`) reads into a `time.DateTime` or a `toml.OffsetDateTime`, and a local date (`2026-12-08`) into a `time.Date`. A local date and time reads into a `toml.LocalDateTime` and a time of day into a `toml.LocalTime`, which `time` does not have.
- `time.DateTime` leaves out the first and the last day of TOML's range (`0001-01-01T00:00:00Z`). Such a value is `error.Overflow` there, and `toml.OffsetDateTime` holds it.
- `toml.Value` has a case for each TOML type (`str`, `int`, `float`, `bool`, `datetime`, `local_datetime`, `local_date`, `local_time`, `array`, `table`). `v['key']` and `v[0]` panic when there is no such key or element; `v.get('key')` and `v.at(0)` give `none`.
- TOML has no null, so `encode` refuses `none` in an array with `error.Type`. An integer beyond `int` is a syntax error.
- `encode` writes the plain keys of a table first, then its tables as `[a.b]` sections and its arrays of tables as `[[a.c]]` sections. Comments and the layout of a document that was read are not kept, so a script that changes a file and writes it back drops its comments.
- `toml.stringify(table)` writes a `Table`. It is `error.Type` for what a document cannot hold, such as a key twice in a table made by hand.
- A byte order mark at the start of a document is left out. The year 0000 and a leap second (`23:59:60`) are syntax errors: `time` does not hold them.
- The errors are `toml.ParseError` (`Syntax`, `Unicode`), `toml.ConvertError` (`Type`, `MissingField`, `Overflow`, `UnknownField`), `toml.Error` (both, of `decode`) and `toml.EncodeError` (`Type`).
- For a key or a table defined twice, `diag.msg` tells where it was defined first, such as '`server` is already a table defined at line 3.', and `diag.line` and `diag.col` are the place of the second definition. Each call clears the `Diag` it is given.
- `use toml` loads `time` too: it adds about 3 ms to the start of a script.

A schema or a configuration reads best in two steps. `toml.decode` reads the file into types that mirror it, with a string where the file has a name. A function then makes the types that the program works with, where the name has become an enum case and a pattern a compiled `regex.Regex`. That step reports a mistake in the file before any work starts, and the code after it checks nothing again (`examples/csv_check.cy`):
```cy
use toml

type Kind enum:
    case str
    case int

type ColumnSpec:
    name str
    kind str = 'str'

type Column:
    name str
    kind Kind

fn column(spec ColumnSpec) -> !Column:
    kind := switch spec.kind:
        case 'str' => Kind.str
        case 'int' => Kind.int
        else       => return error.UnknownKind
    return Column{name: spec.name, kind: kind}

type Spec:
    columns []ColumnSpec

spec := toml.decode(Spec, '[[columns]]\nname = "id"\nkind = "int"\n')!
print(column(spec.columns[0])!.kind)                       --> Kind.int
print(column({name: 'x', kind: 'date'}).unwrap_error())    --> error.UnknownKind
```

### XML.
The `xml` module parses XML 1.0 into a tree of elements, finds elements with short paths, and writes a tree back (Python's `xml.etree.ElementTree`, Go's `encoding/xml`). It is written in Cyber, so it also runs in isolated VMs and in the browser.

`xml.parse(src)` returns the root element. `find` and `find_all` take a small part of XPath, and `text` and `attr` read what is inside:
```cy
use xml

feed := xml.parse('<feed><entry id="1"><title>Hello</title></entry><entry id="2"><title>Bye</title></entry></feed>')!
for feed.find_all('entry') |e|:
    print('%{e.attr("id").?}: %{e.find("title").?.text()}')
--> 1: Hello
--> 2: Bye
print(feed.find("entry[@id='2']/title").?.text())    --> Bye
print(feed.find('entry[1]').?.attr('id').?)         --> 1
```
- A path is steps between `/`: a name as written (`item`, `soap:Body`), `*`, `.`, `{uri}local` for a name in a namespace and `{uri}*` for any element of one. `//` finds the next step at any depth (`.//item`), in document order. The predicates `[@id]`, `[@id='7']` and `[2]` pick among the matches; a position counts from 1 among the elements that pass the other predicates. A path outside these rules panics.
- `text()` joins the texts of the element itself, and `all_text()` also takes those of the elements inside it. `elements()` lists the child elements, and `children` holds the `xml.Node` values: `element`, `text` and `comment`.
- An element that holds only elements and whitespace, as in an indented document, loses its whitespace texts. An element with other text keeps them, so `<p>big <b>red</b> <i>car</i></p>` keeps the space between `b` and `i`; `<p><b>big</b> <i>car</i></p>` has no other text and loses it, so read a document of mixed content such as XHTML with `whitespace: true`. Comments are left out. `xml.ParseOptions` keeps both: `{whitespace: true, comments: true}`. A CDATA section becomes text, joined with the text around it.
- An element keeps its name as written, with its prefix, and `ns` holds the URI of its namespace. A prefix that is not bound is `error.Syntax`.

A DTD with declarations (`<!DOCTYPE x [ ... ]>`) is `error.Dtd`, so no entity expands: the entity bombs and the external entities (XXE) of other parsers cannot happen. A DOCTYPE with only a public or system name, as in a property list or XHTML, is skipped, and nothing is fetched. Only the five entities `&lt;`, `&gt;`, `&amp;`, `&quot;` and `&apos;` and character references are read. A document that is not well-formed is `error.Syntax`, and `xml.parse(src, opts, &&diag)` says where. A declared encoding other than UTF-8 is `error.Encoding`, unless the document holds only ASCII and the encoding is one of the single-byte encodings such as `ISO-8859-1`, as in old feeds. Elements nest to 256 levels, or `max_depth`.

`xml.decode(T, src)` fills a struct by the names of its fields, as Go's `encoding/xml` does without tags: a field takes the attribute or the child element of its name (the prefix left out, and `_` matching `-`), `_text` takes the text of the element itself, and a slice takes every child element of its name. What no field takes is left out:
```cy
use xml

type Entry:
    id    int
    title str
    tag   []str

type Feed:
    entry []Entry

feed := xml.decode(Feed, '<feed><entry id="1"><title>Hi</title><tag>a</tag><tag>b</tag></entry></feed>')!
print('%{feed.entry[0].id} %{feed.entry[0].title} %{feed.entry[0].tag.len()}')    --> 1 Hi 2
```
A struct field takes the first child element, and an `xml.Element` field keeps it as a tree. A missing field takes its default value, an optional is `none` and a slice is empty; without one it is `error.MissingField`. A text that is not of the type is `error.Type`, and a number that does not fit is `error.Overflow`. `xml.decode(T, src, &&diag)` puts the place in `diag.path`, as `/feed/entry[2]/@id`. `xml.to(T, &el)` converts an element that was parsed or built.

`xml.reader(src)` gives the events of a document one at a time, for a large document or one where only a few elements matter. `xml.encode(el)` writes a tree, with `{indent: '  ', declaration: true}` for an indented document with the XML declaration:
```cy
use xml

var doc xml.Element = xml.element('config')
doc.set_attr('version', '2')
doc.add(xml.element('name', 'a < b'))
print(xml.encode(doc)!)    --> <config version="2"><name>a &lt; b</name></config>

r := xml.reader('<log><e level="warn">disk</e><e level="info">ok</e></log>')
while r.next()! |ev|:
    switch ev:
        case .start |el|:
            if el.attr('level') |level|:
                print(level)
        else: pass
--> warn
--> info
```
Indentation goes only into elements without text, so a text never gains whitespace. A name that is not an XML name, a comment with `--` and a control character are `error.Invalid`.

### Binary data.
The `binary` module reads and writes numbers in bytes, as file formats and network protocols store them (Go's `encoding/binary`, Python's `struct`, Node's `Buffer.readUInt32LE`):
- `binary.read(T, data, at, endian)` takes a number of type `T` out of `data` from the index `at`.
- `binary.write(data, at, value, endian)` puts one in.
- `binary.append(&&buf, value, endian)` adds one at the end.

The types are `byte`, `r16`, `r32` and `r64` (unsigned), `i8`, `i16`, `i32` and `int` (signed), and `f32` and `float`. The `Endian` is `.little` or `.big`, and a one-byte type needs none. A read or write past the end panics.

An unsigned value prints as a character (`byte`, `r32`) or in hex (`r16`, `r64`), so `int(x)` gives the number to compute and print with:
```cy
use binary

var out []byte = {}
binary.append(&&out, r32(0x89504e47), .big)
binary.append(&&out, i16(-2), .little)
print(out.len())                           --> 6
print(binary.read(i16, out, 4, .little))   --> -2
```
The type of the value sets how many bytes it takes: `binary.append(&&buf, 5, .little)` writes an `int` of eight bytes, and `r16(5)` writes two.

A `binary.Reader` reads one value after another from the start of some data, as for the header of a file:
- `read(T, endian)` reads a number.
- `take(n)` gives the next `n` bytes.
- `take_until(b)` gives the bytes up to a delimiter, such as the NUL of a C string.

It also has `skip(n)`, `rest()`, `pos` and `remaining()`. When the data ends first, a read is `error.EndOfData` and moves nothing. The Reader and the slices of `take` share the bytes of the data. A copy of a Reader (`saved := r`) reads on from the same place, to look ahead:
```cy
use binary
use os

fn png_header(path str) -> !str:
    r := binary.Reader(os.read_file_bytes(path)!)
    if r.take(8)! != []byte{0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n'}:
        return error.NotPng
    length := int(r.read(r32, .big)!)   -- 13
    kind := str(r.take(4)!)             -- IHDR
    return '%{kind} %{length}'
```

### CBOR.
The `cbor` module reads and writes CBOR (RFC 8949), a compact binary form of data like that of JSON. Small devices use it, often as the payload of CoAP (Python's `cbor2`, Rust's `ciborium`). Its functions follow those of `json`:
- `cbor.encode(x)` turns a Cyber value into bytes, and `cbor.decode(T, data)` turns the bytes into a `T`.
- `cbor.parse(data)` gives a `cbor.Value`, for data whose shape is not known.

```cy
use cbor

type Reading:
    name str
    temp float

data := cbor.encode(Reading{name: 'attic', temp: 21.5})!
print(data.len())                          --> 20
print(cbor.decode(Reading, data)!.temp)    --> 21.5
print(cbor.parse(data)!['name'])           --> Value.str('attic')
```
Structs, optionals, enums, choices and default values convert as they do in `json`. A number does not convert to `str`. CBOR has more kinds of data than JSON:
- `[]byte` is written as bytes, and not as an array of numbers.
- The keys of a map can be numbers, which devices use to save space. `v[2]` reads the member with the key 2, and a `Map[int, T]` converts too. The fields of a struct are always written with their names.
- A tag is a number that gives a value a meaning, such as 1 for a time. `cbor.tag(1, value)` makes one, and `v.as_tag()` gives its `number` and `value()`. Nothing is converted by its tag. A tagged value converts to `T` as the value in the tag, so a tagged time reads as an `int`. A tag number must fit `int`.
- An integer beyond `int` is a `Value.uint` or `Value.nint`, and is not rounded to a float.

```cy
use cbor

v := cbor.parse({0xa2, 0x00, 0x63, 't', 'm', 'p', 0x02, 0xf9, 0x4d, 0x60})!    -- {0: "tmp", 2: 21.5}
print(v[0])                                                  --> Value.str('tmp')
print(v[2].as_float().?)                                     --> 21.5
print(cbor.parse(cbor.encode(cbor.tag(1, cbor.Value.int(1700000000)))!)!.as_tag().?.number)    --> 1
```
- `encode` writes each number and length in its shortest form. A float takes 2, 4 or 8 bytes, whichever is the first to keep its value. `cbor.encode(x, {deterministic: true})` also sorts the keys of maps by their bytes, for data that is signed or compared.
- `encode` returns `error.Unicode` for a `str` that is not UTF-8. Use `[]byte` for such data.
- Reading is strict, for input that you do not trust. Bytes after the value, a key that is in a map twice, and values that nest deeper than 256 levels (16 in the key of a map) are `error.Syntax`. Text that is not UTF-8 is `error.Unicode`. A length that goes past the end of the input fails before it takes memory. The value can still take a few hundred times the memory of the input, so limit the size of what you read from a network.
- Keys that differ in CBOR can be the same in a `Map`: `1` and `1.0` both convert to the `int` 1. That is `error.Type`.
- A `cbor.Diag` tells why and where: `pos` is the offset of the byte, and `path` the place of a value that did not convert.
- `cbor.decode(T, data, {strict: true, ignore_unknown: false}, &&diag)` converts strictly, as `json` does, for a message from a client. `strict` refuses a float for an integer, also a whole one such as `2.0`, in a field or a key of a `Map`; an integer still converts to a float. `ignore_unknown: false` refuses a member of a map that no struct field takes, also one with a number as its key, with `error.UnknownField` at its path, before the fields of that struct convert. A key twice is always `error.Syntax`, and a number never converts to `str`. These stay as they are with `strict`: an integer converts to a float, rounded when the float cannot hold it; a tagged value converts as the value in the tag; `undefined` is `none` for an optional. `cbor.to(T, v, opts)` takes the same options.
- A key in `diag.path` is escaped as in JSON (`$["a\"b"]`), bytes are shown in hex (`$[h'0aff']`), and a key longer than 64 bytes is cut with `...`, so a key from the input cannot make the path long or break a line of a log.

```cy
use cbor

var diag cbor.Diag = {}
try:
    _ = cbor.parse({0x82, 0x01, 0x61, 0xff}, &&diag)!
else |err|:
    print('%{err} at %{diag.pos}: %{diag.msg}')    --> error.Unicode at 2: The string is not valid UTF-8.
```

### CoAP.
The `coap` module asks small devices for data, as `http` asks web servers. CoAP (RFC 7252) is like HTTP in small UDP messages (Python's `aiocoap`, C's `libcoap`):
```cy
use coap
use time

fn read_sensor() -> !str:
    res := coap.get('coap://192.168.1.20/sensors/temp', {timeout: time.seconds(10)})!
    if !res.ok():
        return error.Failed
    return res.text()
```
- `res.status` is written as in HTTP: 205 for 2.05 (Content), 404 for 4.04. A response with any status is a `Response`. An error means that no response came, or one that cannot be used.
- `res.payload` is the data as bytes, `res.text()!` reads it as text and `res.cbor(T)!` as CBOR. `res.content_format()` tells the format, and `res.option(coap.ETag)` gives another option.
- `coap.request(method, url, opts)` sends another method, with `opts.payload` and its `content_format`. A payload of more than 1024 bytes goes in blocks, up to 64 MiB, or less when the server wants smaller blocks. The methods are `'GET'`, `'POST'`, `'PUT'`, `'DELETE'`, `'FETCH'`, `'PATCH'` and `'IPATCH'`.

A `Client` sends more than one request to a server from one socket, which saves looking up the host each time:
```cy
use cbor
use coap

type Reading:
    name str
    temp float

fn update(host str) -> !Reading:
    cl := coap.connect('coap://' + host)!
    _ = cl.request('PUT', '/led', {payload: 'on'.to_bytes(), content_format: coap.TextPlain})!
    return cl.get('/reading', {accept: coap.Cbor})!.cbor(Reading)
```
- A request that gets no answer is sent again after 2 to 3 seconds, and then after twice as long each time, up to 4 times. `ack_timeout` and `max_retransmit` change that. `error.TimedOut` comes after `timeout`, which is 93 seconds when it is not given, or when the last wait ends. UDP does not tell that nobody listens on a port, so that is `error.TimedOut` too. With `confirmable: false` the request is sent once.
- `error.Reset` means that the server rejected the message.
- A large response comes in blocks (RFC 7959), and `get` joins them. More than `max_payload` bytes (1 MiB) are `error.TooLarge`. Blocks that do not fit together, as when the resource changes meanwhile, are `error.BadResponse`: ask again.
- A name uses the first of its addresses. Give an address in the URL to choose another one. A link-local IPv6 address has its network interface after `%25`: `coap://[fe80::1%25en0]/temp`.
- The messages are not encrypted, and anyone in the network can answer in the name of the server. Use CoAP in a network that you trust. `coaps`, multicast addresses and `255.255.255.255` are `error.Unsupported`.

`coap.serve(sock, handler, opts)` is a server. It works like [`http_server.serve`](#http-server): a function from a `Request` to a `Response`, on one thread, with a fiber for each request.
```cy
use coap
use net

type Room:
    temp float = 21.5
    led  bool = false

fn handler(room ^Room) -> coap.Handler:
    return fn(req &coap.Request) -> !coap.Response:
        switch '%{req.method} %{req.path}':
            case 'GET /temp': return coap.text('%{room.temp}')
            case 'PUT /led':
                room.led = req.text()! == 'on'
                return coap.Response{status: 204}
            else: return coap.Response{status: 404}

fn main() -> !void:
    sock := net.udp_bind('0.0.0.0', coap.Port)!
    sock.join_group('224.0.1.187')!      -- To be found: `GET coap://224.0.1.187/.well-known/core`.
    coap.serve(move sock, handler(^Room{}), {
        signals: {.interrupt, .terminate},
        links: {{path: '/temp', rt: 'temperature-c'}, {path: '/led'}},
    })!
```
- `coap.text(text)` and `coap.cbor(value)!` make responses with their content format. `coap.Response{status: 204}` has none.
- `req.cbor(T)!` reads the payload of a request as CBOR. For a payload from a device you do not control, `req.cbor(T, {strict: true, ignore_unknown: false}, &&diag)` takes the options of `cbor.decode`. A handler that returns the error with `!` answers 5.00, so a bad payload is better answered with 4.00 by the handler: `p := req.cbor(T, opts, &&diag) !else: return coap.text('%{diag.path}: %{diag.msg}', 400)`. `res.cbor(T, opts)` takes the options too.
- A client repeats a request when it hears nothing. The server answers the copy with the first answer, and the handler runs once. It remembers the last 4096 requests (`max_remembered`), each for up to 247 seconds.
- When a handler takes longer than a second (`ack_delay`), the client is told to wait, and the answer is sent until the client acknowledges it. A handler that computes keeps the server from that, so give long work to a thread: `(spawn work(x)).await()`.
- The payload of a `GET` that is larger than 1024 bytes goes out in blocks, and the handler runs for each block. The client sees by an `ETag` that the payload changed between two blocks.
- Clients look for resources at `/.well-known/core` (RFC 6690). The server answers from `links`, also when the query filters them (`?rt=temperature*`).
- A `GET` or `FETCH` whose `Accept` is another format than that of the response is answered with 4.06.
- A request to a multicast group is answered after a random time of up to 5 seconds (`leisure`), and only when the answer is a 2.xx with a payload. `req.multicast` tells such a request.
- A request with an option that must be understood is answered with 4.02. List an option in `critical` when the handler looks at it itself, such as `coap.IfMatch`. A request with more than 256 options is rejected with a reset, or dropped when it is not confirmable.
- A payload that comes in blocks is joined before the handler runs, up to 1 MiB (`max_payload`). A larger one is answered with 4.13. At most 64 payloads wait for more blocks at a time, 16 of one address, and a further one is answered with 5.03.

`coap.observe(url)` follows a resource (RFC 7641). The server sends its state now and each time that it changes, so the program does not have to ask again and again:
```cy
use coap

fn watch() -> !void:
    obs := coap.observe('coap://192.168.1.20/temp')!
    while obs.next()! |res|:
        print(res.text()!)
```
- `next` waits for the next state. When the resource changes faster than the program reads, states in between are left out. After a pause, the first state can be an older one, and the last one follows at once. After a pause of more than 30 seconds, `next` asks the server again.
- It returns `none` when no more states come: the server does not let the resource be observed, or the last response was an error, such as 4.04.
- After the time for which a state counts (`Max-Age`, 60 seconds when the server does not say), `next` asks the server again and returns the answer. So a server that is gone is `error.TimedOut`, and the program does not wait for ever.
- `obs.close()` tells the server to stop. An observation that goes out of scope does the same.

A server lets clients observe with a `coap.Notifier`. It has the paths, and the program calls `changed` when one of them changes. The server then runs the handler again for each client that observes the path:
```cy
use coap
use net
use time

type Room:
    temp float = 21.5

fn handler(room ^Room) -> coap.Handler:
    return fn(req &coap.Request) -> !coap.Response:
        if req.path == '/temp':
            return coap.text('%{room.temp}')
        return coap.Response{status: 404}

fn measure(room ^Room, news coap.Notifier):
    while:
        time.sleep(time.seconds(10))
        room.temp += 0.1
        news.changed('/temp')

fn answer(room ^Room, news coap.Notifier) -> !void:
    coap.serve(net.udp_bind('0.0.0.0', coap.Port)!, handler(room), {notifier: news})!

fn main() -> !void:
    room := ^Room{}
    news := coap.Notifier.new({'/temp'})     -- `'/rooms/*'` stands for all paths that begin like it.
    scope |s|:
        s.start(measure, {room, news})
        s.start(answer, {room, news})
```
- Start the server with `s.start` too. The fibers of a `scope` run when its body ends, so a `coap.serve` in the body would keep `measure` from running.
- Each client acknowledges a state before it gets the next one. Changes in between are sent as one, with the last state. A client that does not acknowledge, or rejects, is forgotten.
- A handler that sets `coap.MaxAge` decides how long a state counts. At most 1024 observations are open at a time, 256 of one address. A further client gets the state once.

`examples/sensor_gateway.cy` puts this together with [`http_server`](#http-server): a fiber for each sensor writes its last state into a `^Board`, and the HTTP handler answers from it as JSON. All of them run on one thread, so the board needs no lock. The fiber of the HTTP server returns an error when the server stops, which cancels the fibers that follow the sensors.

`coap.Message` with `encode()` and `coap.decode(data)` are the messages alone, for a program with its own socket:
```cy
use coap

m := coap.Message{code: 1, id: 7, options: {{number: coap.UriPath, value: 'temp'.to_bytes()}}}
data := m.encode()!
print(data.len())                                              --> 9
print(str(coap.decode(data)!.option(coap.UriPath).?))          --> temp
```

### Redis.
The `redis` module is a client of Redis and of the servers that speak its protocol, such as Valkey (Python's `redis-py`, Go's `go-redis`). A backend keeps its sessions, caches, counters and queues there, so that each process stays without state:
```cy
use redis
use time

fn count_visit(user str) -> !int:
    r := redis.connect('redis://127.0.0.1:6379')!
    n := r.incr('visits:%{user}')!
    _ = r.expire('visits:%{user}', time.hours(24))!
    return n
```
- The URL is `redis://host:port/db`, with `redis://user:password@host` or `redis://:password@host` for a password (`%` escapes a character in it), or `unix:///run/redis.sock?db=1&password=...` for a Unix socket. `rediss://` is `error.Unsupported`: there is no TLS, so keep the server on the same computer or in a network that you trust.
- `connect` asks for RESP3, the protocol of Redis 6 and later, and falls back to RESP2 when the server does not have it. `{protocol: 2}` keeps to RESP2. `r.protocol()` tells which one it speaks.
- `{timeout: time.seconds(5)}` limits the time to connect and to wait for each reply. Without it the client waits as long as it takes. `{name: 'worker-1'}` names the connection for `CLIENT LIST`.
- `get`, `set`, `del`, `exists`, `incr`, `expire`, `ttl`, `hget`, `hset`, `hdel`, `hgetall`, `lpush`, `rpush`, `lpop`, `rpop`, `lrange`, `publish` and `keys` are the common commands with Cyber types: `get` gives `?str`, `ttl` a `?time.Duration` and `hgetall` a `Map[str, str]`. `get_bytes`, `set(key, bytes)` and `set(key, bytes, opts)` are for values that are not text.
- `set(key, value, {ttl: time.seconds(30), nx: true})` stores only a missing key, and returns whether it did, as a lock wants. `xx` stores only a key that is there, and `keep_ttl` keeps its time. A time goes to the server in milliseconds, rounded up, and a time that is not positive is `error.InvalidArgument`.
- `keys(pattern)` goes over the keys with `SCAN`, which does not block the server as `KEYS` does.
- `blpop(keys, wait)` and `brpop(keys, wait)` take an element of the first list that has one, and wait on the server up to `wait` when all are empty, so a worker waits for jobs without asking again and again. They give `?redis.Popped`, with the `key` of the list and the `value`, or `none` after `wait`:
```cy
use redis
use time

fn work(r &&redis.Client) -> !void:
    while:
        job := r.blpop({'jobs:high', 'jobs:low'}, time.seconds(30))! ?else continue
        print('%{job.key}: %{job.value}')
```

`r.call(args)` sends any command, with the words that `redis-cli` takes, and returns a `redis.Value`:
```cy
use redis

fn scores(r &&redis.Client) -> !void:
    _ = r.call({'ZADD', 'board', '12.5', 'ann', '9', 'bob'})!
    v := r.call({'ZRANGE', 'board', '0', '-1', 'WITHSCORES'})!
    print(v.text())               -- [["bob", (double) 9.0], ["ann", (double) 12.5]] with RESP3
    print(r.call({'ZSCORE', 'board', 'ann'})!.as_float().?)     -- 12.5
```
- A `Value` is `null`, `simple` (a status such as `OK`), `error`, `int`, `bulk` (bytes), `array`, and with RESP3 also `double`, `bool`, `big`, `map`, `set` and `push`. `as_str()`, `as_int()`, `as_float()`, `as_bool()`, `as_bytes()`, `as_array()` and `as_map()` read it as an option. `as_float` and `as_map` read the forms of both protocols: a score is a `double` in RESP3 and text in RESP2, and a hash a `map` in RESP3 and a flat `array` in RESP2. `text()` prints it as `redis-cli` does.
- An error of the server is `Value.error` here, not a failure: `call` fails only when the connection does.
- `call` does not take the commands whose replies do not come one for each command, or that change the state that the client keeps: those of channels (`SUBSCRIBE`, ...), `HELLO`, `RESET`, `MONITOR`, `SYNC`, `PSYNC`, `CLIENT REPLY`, `QUIT` (use `close`), and `CLIENT TRACKING` and `CLIENT CACHING`, whose pushes the client does not read, are `error.InvalidArgument`.

The functions with Cyber types turn an error of the server into a failure. The first word of its text picks the error: `error.WrongType` for a key of another kind, `error.Auth` for a missing or wrong password, `error.NoPermission`, `error.NoScript`, `error.ReadOnly` for a replica, `error.Busy` for a server that cannot answer now, and `error.Reply` for the others. `r.last_error()` has the whole text:
```cy
use redis

fn name_of(r &&redis.Client, key str) -> !str:
    name := r.get(key) !else |err|:
        print('%{err}: %{r.last_error()}')     -- error.WrongType: WRONGTYPE Operation against a key ...
        return err
    return name ?else 'nobody'
```

`r.pipeline(cmds)` sends commands together and returns their replies, which saves a round trip for each. `r.transaction(cmds)` runs them between `MULTI` and `EXEC`, so that no other client runs a command between them:
```cy
use redis
use time

fn hit(r &&redis.Client, ip str) -> !bool:
    key := 'rate:%{ip}'
    replies := r.transaction({{'INCR', key}, {'PEXPIRE', key, '60000', 'NX'}})!
    return replies[0].as_int().? <= 100
```
- A command that fails while the transaction runs, such as `INCR` of a list, is a `Value.error` in the replies, and the others still run. A command that the server rejects before (a wrong name or number of arguments) keeps all from running: its error is the failure.
- After `r.call({'WATCH', key})!`, `transaction` fails with `error.Aborted` and runs nothing when another client changed the key. Read, compute, and try again. `MULTI`, `EXEC`, `DISCARD` and `WATCH` among the commands are `error.InvalidArgument`.
- `MULTI` goes alone first, and the commands follow only when it succeeded, so they never run outside of the transaction.

`subscribe` and `psubscribe` listen to channels, and `next_message` waits for a message. `next_message(timeout)` returns `none` when none came in time, and the connection stays usable:
```cy
use redis

fn listen() -> !void:
    r := redis.connect('redis://127.0.0.1')!
    r.subscribe({'orders'})!
    r.psubscribe({'log.*'})!
    while:
        m := r.next_message()!
        print('%{m.channel}: %{m.text()!}')    -- `m.pattern` is the pattern that matched, or ''.
```
- With RESP3 the client still runs other commands while it listens. With RESP2 it takes only `subscribe`, `unsubscribe` and `next_message` (`error.Subscribed`) until it unsubscribes from all, so use a client of its own for that.
- `next_message` waits as long as it takes: `timeout` of `connect` does not count there. Up to 10000 messages wait to be read (`redis.MaxPushes`), and past that the oldest is dropped.

A `Client` is one connection, and its commands go one after another, so two fibers do not use one client together. When the connection breaks, bytes come that are not a reply, or a reply is too late, the command fails, and the next command connects again: it logs in, selects the database and subscribes again. The command that failed is not sent again, since it may have run, so a program that wants it again sends it again. A break while a `WATCH` or a `MULTI` of `call` holds, or after a command that changed the connection (`SELECT`, `AUTH`, `CLIENT SETNAME`), keeps the client closed instead, since a new connection would lose that silently: each command is `error.Closed` until `r.reconnect()`. After a pause of more than a second, a command first looks whether the server closed the connection meanwhile (its `timeout`, a restart), and connects again before it sends. `{reconnect: false}` keeps the client closed after a failure instead: each command is then `error.Closed` until `r.reconnect()`. `timeout` counts for a whole reply. `blpop` and `brpop` wait `wait` longer than it, and `call(args, timeout)` gives one command a time of its own, such as `r.call({'XREAD', 'BLOCK', '5000', 'STREAMS', 's', '$'}, time.seconds(6))`, or `none` for as long as it takes.

A server answers many requests at once, so its handlers take a connection from a `redis.Pool` for each request. `pool.get()` lends a `Client`, which goes back to the pool when it goes out of scope:
```cy
use http_server
use net
use redis
use time

fn handler(pool redis.Pool) -> http_server.Handler:
    return fn(req &http_server.Request) -> !http_server.Response:
        r := pool.get()!
        n := r.incr('hits:%{req.path}')!
        return http_server.text('%{n}')

fn main() -> !void:
    pool := redis.pool('redis://127.0.0.1:6379', {size: 20, client: {timeout: time.seconds(2)}})!
    http_server.serve(net.listen('127.0.0.1', 8080)!, handler(pool), {signals: {.interrupt, .terminate}})!
```
- A `Pool` is a handle: the copy in the closure shares the connections. `redis.pool` connects once at the start, so that a wrong address or password shows there.
- `size` (10) is the most connections at a time. When all are lent, `get` waits in its fiber for one to come back, up to `wait` (5 seconds), and then fails with `error.Exhausted`. The fibers that wait get one in the order they came, as soon as one comes back. Outside of a fiber nothing could give one back, so `get` fails at once. A fiber that holds all connections and asks for one more waits for itself.
- A connection goes back only when nothing that a command started is left on the server: one after `SELECT`, `AUTH`, `CLIENT SETNAME` (also inside a `transaction`), an open `MULTI` or `WATCH`, or a subscription is closed instead, as is one that broke or was closed, and one whose reply was not read because its fiber was cancelled. So the next request never gets the database or the user of another one, or the reply of another command.
- An idle connection older than `idle_timeout` (5 minutes), or one older than `max_lifetime` (none by default), is closed instead of lent. `pool.stats()` tells how many are open and idle, for a health check. `pool.close()` closes them.
- The three pools of `redis`, `postgres` and `mysql` are made with the `pool` module, which a module that lends connections of its own can use too: it counts the connections, keeps the idle ones and queues the fibers that wait (see `docs/std/pool.md`).
- `http_server.serve` runs its handlers as fibers on one thread, so they share one pool. A pool that goes to another thread, as with `serve_parallel` or `spawn`, is a new and empty pool there: each request thread of `serve_parallel` connects for itself. A `Client` cannot be sent at all.
### PostgreSQL.
The `postgres` module is a PostgreSQL client that speaks the wire protocol itself, without libpq (Go's `pgx`, Python's `asyncpg`, Zig's `pg.zig`). `connect` takes a URL as libpq does, or a `pg.Config`:
```cy
use pg 'postgres'

db := pg.connect('postgres://app:secret@localhost/shop')!
_ = db.exec('INSERT INTO users(name, age) VALUES ($1, $2)', {.str('ann'), .int(31)})!

type User:
    id   int
    name str
    age  ?int

for db.query(User, 'SELECT id, name, age FROM users WHERE age > $1', {.int(20)})! |u|:
    print('%{u.id} %{u.name}')
n := db.query_one(int, 'SELECT count(*) FROM users')!
```
The arguments are `pg.Param` values (`.null`, `.bool`, `.int`, `.float`, `.str`, `.bytes`) for `$1`, `$2`, ... They go to the server apart from the statement (the extended protocol), so a value never changes the SQL. A `.str` goes as text that the server converts to the type of its column, so a date, a `numeric` or a `uuid` can be given as text.

`query(T, sql, args)` reads every row into a `T`:
- a struct: each field takes the column of its name. A missing column is `error.Type`, and so are two columns of the name of a field (name them apart with `AS` in a join). Other columns are left out.
- a type of one column: `int`, `float`, `bool`, `str` or `[]byte` (`bytea`), or an option of one.
- `pg.Row`, with the names of the columns and the text of each value, `row.get('name')`.

SQL NULL goes into an option as `none`, and into another type it is `error.Type`. A column of another type, such as a `timestamptz` or a `numeric`, can be read as `str`. `query_one` gives the first row, and `error.NoRows` when there is none. `exec(sql)` without arguments may hold several statements, and gives the number of rows that the last one changed.

A statement that the server refuses is `error.Server`. `db.last_error()` then gives a `pg.ServerError` with the SQLSTATE `code` (`23505` for a duplicate key), the `message`, and the `detail`, `hint` and `position` when the server sent them. The connection stays usable. `error.Type` fills `last_error()` too, with an empty `code`. A connection that broke is `error.Protocol` or an `os.Error`, and every later call on it is `error.Closed`.

A login that fails is `error.Auth` (or `error.Server` for a database that does not exist). Since there is no connection to ask, `connect(url, &&why)` fills a `pg.ServerError`:
```cy
var why pg.ServerError = {}
db := pg.connect(url, &&why) !else |err|:
    print('%{err}: %{why.message}')
    return err
```
It logs in with SCRAM-SHA-256, MD5 or a clear password, as the server asks. A SCRAM server must prove that it knows the password too: one that ends the login without its signature is `error.Auth`, and so is one that asks for more than `pg.MaxScramRounds` (1000000) rounds. `connect_timeout` bounds the whole login, not each read. A 0 byte in the user, the database, the password or a statement is `error.InvalidArgument`, since the protocol ends those strings at a 0 byte. A host that starts with `/` is the directory of a Unix socket (`postgres:///shop?host=/tmp`). Over the network it uses TLS when the server has it (below). One connection runs one statement at a time; a fiber that waits for the server lets the other fibers of its thread run.

#### Transactions.
`db.transaction(f)` runs `f` between `BEGIN` and `COMMIT`, and rolls back when `f` returns an error. `f` gets the connection and may return a value. It takes a lambda or a closure:
```cy
order := db.transaction(fn(tx &&pg.Conn) -> !int:
    id := tx.query_one(int, 'INSERT INTO orders(total) VALUES ($1) RETURNING id', {.int(30)})!
    _ = tx.exec('UPDATE stock SET n = n - 1 WHERE item = $1', {.int(7)})!
    return id)!
```
A `transaction` inside `f` is a savepoint: an error rolls back only its part, and the outer one goes on. So is a `transaction` in a transaction that `exec('BEGIN')` opened. A statement that the server refused aborts the whole transaction even when `f` handled the error, so the transaction is rolled back and the result is `error.Server` with SQLSTATE `25P02`. An `f` that ends the transaction itself with `exec('COMMIT')` or `exec('ROLLBACK')` gets `error.Server` with SQLSTATE `25000`, though what its `COMMIT` committed stays.

A fiber that is cancelled in a statement or in the `f` of a `transaction` runs no `!else`, so the connection is left in the middle of an answer or of a transaction. The next call on it is `error.Closed`; connect again.

#### Pools.
`pg.pool(url, opts)` gives connections to the fibers of a thread, such as the handlers of `http_server.serve`, as the [`redis`](#redis) pool does. `pool.get()` lends a `Conn`, which goes back to the pool when it goes out of scope:
```cy
db := pg.pool('postgres://app@localhost/shop', {size: 20})!
handler := fn(req &http_server.Request) -> !http_server.Response:
    c := db.get()!
    users := c.query(User, 'SELECT id, name, age FROM users', {})!
    return http_server.json(users)
http_server.serve(move listener, handler, {})!
```
A copy of a `Pool` is the same pool, so a handler or a fiber can hold one. `pool` connects once at the start, so that a wrong address or password shows there. It keeps up to `size` (10) connections, lent and idle together. When all are lent, `get` waits up to `wait` (5 s) and then is `error.Exhausted`; the fibers that wait get a connection in the order they came, as soon as one comes back. Outside a fiber nothing could give one back, so `get` fails at once. A fiber that holds all connections and asks for one more waits for itself.

A connection comes back only when it is clean. One left in a transaction, broken, or left by a fiber that was cancelled in a statement or a `transaction` is closed instead, without a rollback: closing it ends its transaction on the server. An idle connection older than `idle_timeout` (5 min), or one older than `max_lifetime`, is closed instead of lent. A lent `Conn` that the program closes with `close()` is dropped from the pool. The pool does not reset a connection: what a statement set on it, such as `SET`, `LISTEN`, a temporary table or an advisory lock, stays for the next borrower, so undo it before the `Conn` goes out of scope. An idle connection that the server dropped, as when it restarted, is lent as it is: its first statement fails, and the next `get` opens a new one. `pool.stats()` tells the open and the idle connections, `pool.last_error()` why the last connection that the pool opened failed, and `pool.close()` closes them. A `Conn` whose last statement failed leaves its `ServerError` on the pool as it comes back, so a handler that gets `error.Server` from a function that borrowed the `Conn` reads the reason from `pool.last_error()`:
```cy
fn find(pool pg.Pool, id int) -> !Task:
    db := pool.get()!
    return db.query_one(Task, 'SELECT id, title FROM tasks WHERE id = $1', {.int(id)})

task := find(pool, 7) !else |err|:
    if pool.last_error() |e|:
        eprint('%{e.code} %{e.message}')
    return err
```
Fibers of one thread switch only where one waits, so no other `Conn` comes back in between: read it before anything waits. The next `get` clears it, and a `Conn` that comes back after a statement that went well leaves `none`. `pg.pool(cfg, opts, &&why)` tells why the first connection of a pool failed, as `connect(cfg, &&why)` does. An idle connection that the server dropped fails the request that borrows it, and nginx does not send a request that got 503 to another server by default. A pool that is sent to another thread, as in a handler of `serve_parallel`, is a new and empty pool there with the same options, since a connection cannot be shared between threads.

#### Timeouts and cancel.
`Config.statement_timeout` makes the server cancel a statement that runs longer, with `error.Server` and SQLSTATE `57014`. It counts whole milliseconds, and a time under one millisecond is one; a time of 0 turns the limit off, and one below 0 or over 24 days is `error.InvalidArgument`. `Config.read_timeout` bounds each wait for the server; past it the call is `error.TimedOut` and the connection is given up. `db.cancel_key()` gives a plain value with which `pg.cancel(key)` asks the server, over a new connection, to cancel what the connection runs. Another fiber or thread can call it while the connection waits. `pg.cancel(key, timeout)` waits at most `timeout` in all, for the new connection and for the server to close it. The cancel goes as the connection went: over TLS with the same check when the connection has TLS (`prefer` then requires it), and in clear text otherwise, since anyone who reads the key could cancel the statements of the connection.

#### TLS.
Over the network a connection asks the server for TLS first, as libpq does with `sslmode=prefer`: it uses TLS when the server has it, without checking the certificate, and clear text when the server has none. `Config.ssl` (or `sslmode` in the URL) chooses:
- `.disable` (`disable`): never.
- `.prefer` (`prefer`, and `allow`): the default. A handshake that fails, as with a server that Zig's TLS does not take, connects again in clear text, as libpq does.
- `.require` (`require`): TLS or `error.Unsupported`, without checking the certificate. It hides the traffic from onlookers, not from a server in the middle.
- `.verify_ca` (`verify-ca`): the certificate must come from a trusted root, for any host name.
- `.verify_full` (`verify-full`): also for the host name of `Config.host`. Use it over a network that you do not control.
```cy
db := pg.connect('postgres://app:secret@db.example.com/shop?sslmode=verify-full&sslrootcert=/etc/ssl/db-ca.pem')!
```
`Config.ssl_root_cert` (`sslrootcert`) is the PEM file of the roots to trust, such as the CA that a database service publishes; without it the roots of the system are trusted. As with libpq, `require` with `ssl_root_cert` checks the chain too, and `sslrootcert=system` makes the mode `verify-full` (a mode that does not check is then `error.InvalidUrl`). Text without a certificate is never taken as the system's roots. A certificate that fails is `error.Certificate` and `why.message` names the cause, such as `CertificateHostMismatch`. A Unix socket never uses TLS. TLS 1.3 takes any server; TLS 1.2 takes one with an RSA certificate. `db.close()` sends the end of the session over TLS. There are no client certificates and no channel binding (`SCRAM-SHA-256-PLUS`). The [`tls`](#tls-sessions) module does the TLS.

`exec` gives a count, so a statement that only changes data is written `_ = db.exec(...)!`. A `Config` with an empty `user` takes `PGUSER`, or else `USER`, as libpq does. `db.close()` tells the server that the client leaves; a connection that only goes out of scope closes its socket, which the server logs as a lost client. `COPY` is not supported: `COPY ... FROM STDIN` is `error.Server` and the connection goes on. A statement takes at most 65535 arguments, and more panics. `db.parameter(name)` follows the parameters that the server reports as they change, such as `application_name` after a `SET`.

### MySQL.
The `mysql` module is a MySQL client that speaks the wire protocol itself, without libmysqlclient (Go's `go-sql-driver/mysql`, Python's `PyMySQL`, Rust's `mysql_async`). It works with MySQL 8 and 9 and with MariaDB. `connect` takes a URL or a `mysql.Config`:
```cy
use mysql

db := mysql.connect('mysql://app:secret@localhost/shop')!
_ = db.exec('INSERT INTO users(name, age) VALUES (?, ?)', {.str('ann'), .int(31)})!
id := db.last_insert_id()

type User:
    id   int
    name str
    age  ?int

for db.query(User, 'SELECT id, name, age FROM users WHERE age > ?', {.int(20)})! |u|:
    print('%{u.id} %{u.name}')
n := db.query_one(int, 'SELECT COUNT(*) FROM users')!
```
The arguments are `mysql.Param` values (`.null`, `.bool`, `.int`, `.float`, `.str`, `.bytes`) for the `?` placeholders. A statement with arguments goes as a prepared statement (`COM_STMT_PREPARE`, then `COM_STMT_EXECUTE` with the values in binary, then `COM_STMT_CLOSE`), so a value never changes the SQL. A statement without arguments goes as text (`COM_QUERY`): `exec(sql)` may then hold several statements separated by `;` and returns the count of the last one. A number of arguments that is not the number of placeholders is `error.InvalidArgument`.

`query(T, sql, args)` reads rows as `postgres` does: into a struct whose fields have the names of the columns (`?T` fields take NULL, two columns of one name are `error.Type`), into a type of one column (`int`, `float`, `bool`, `str`, `[]byte` or an option of one), or into `mysql.Row`, which holds the text of each column. Every value is first the text that MySQL gives for it, also from the binary rows of a prepared statement: `DATETIME` as `2026-12-31 23:59:59.125`, `TIME` as `-25:01:02`, `DECIMAL` and `JSON` as they are, `BIGINT UNSIGNED` up to `18446744073709551615`, `FLOAT` with 6 significant digits. A `bool` reads `0` or `1`, as `BOOLEAN` (`TINYINT(1)`) holds. `query_one` without a row is `error.NoRows`. A `DOUBLE` or `FLOAT` column with a fixed number of decimals shows that many (`FLOAT(7,2)` as `1.50`), and `ZEROFILL` pads to the width of the column, as in text. `last_insert_id()` of a `BIGINT UNSIGNED` id of 2^63 or more is below 0, as `int` holds it. The rows of a result are all read before `query` returns, so a huge result takes as much memory.

A statement that the server refuses is `error.Server`; `db.last_error()` gives a `mysql.ServerError` with the error `number` (1062 for a duplicate key), the SQLSTATE `code` and the `message`, and `text()` prints it as the `mysql` client does (`ERROR 1062 (23000): Duplicate entry ...`). The connection goes on after it. `connect(url, &&why)` fills `why` when the login fails: 1045 (a wrong password) and 1044 (a database that the user may not use) are `error.Auth`.

The login takes `caching_sha2_password`, the default of MySQL 8 and 9, and `mysql_native_password` (MariaDB, and MySQL 8 when a user has it). A server that has the password in its cache takes the scramble of SHA-256. When it has not, as after a restart or a `FLUSH PRIVILEGES`, it asks for the password itself, which the client sends only over a Unix socket or over TLS that checked the certificate (`VERIFY_IDENTITY`, or `VERIFY_CA` and `REQUIRED` with `ssl_ca`: `VERIFY_CA` against the roots of the system takes any public certificate); otherwise that login is `error.Auth` with a message that says so. Over TLS that checked nothing a server in the middle could read the password: `Config.allow_unverified_password` (`allow-unverified-password=true`) sends it anyway, as the `mysql` client does. The RSA key exchange that the `mysql` client uses there is not done. When the default plugin of the server is another one, the client answers as `caching_sha2_password`, and the server switches to the plugin of the account; `sha256_password` and the other plugins of an account are `error.Auth`.

The URL is `mysql://user:password@host:port/database`, with `%` escapes. The query takes `socket=/tmp/mysql.sock` for a Unix socket (or a host that decodes to a path, `%2Ftmp%2Fmysql.sock`), `ssl-mode`, `ssl-ca` and `connect-timeout` in seconds; an unknown key is `error.InvalidUrl`. `localhost` is TCP, unlike in the `mysql` client, which takes it for the socket. A user of `''` takes `USER`. `Config.read_timeout` bounds each wait for the server; past it the call is `error.TimedOut` and the connection is given up.

#### TLS.
Over the network a connection asks for TLS when the server offers it, as the `mysql` client does with `--ssl-mode=PREFERRED`: it uses TLS without checking the certificate, and clear text when the server has none or the handshake fails. `Config.ssl` (`ssl-mode` in the URL, in any case) chooses:
- `.disable` (`DISABLED`): never.
- `.prefer` (`PREFERRED`): the default.
- `.require` (`REQUIRED`): TLS, or `error.Unsupported` when the server has none. It does not check the certificate unless `ssl_ca` is given.
- `.verify_ca` (`VERIFY_CA`): TLS with a certificate that a trusted root signed.
- `.verify_full` (`VERIFY_IDENTITY`): that, for the host of the URL. Use it over a network you do not control.

`Config.ssl_ca` (`ssl-ca`) is the PEM file of the roots to trust; without it the roots of the system are trusted. As with `--ssl-ca` of the `mysql` client, roots without a mode mean `VERIFY_CA`, and with `PREFERRED` or `DISABLED` in the URL they are `error.InvalidUrl`. The certificates that MySQL makes itself at the first start (`ca.pem`, `server-cert.pem` in the data directory) name no host, so they pass `VERIFY_CA` with that `ca.pem` and fail `VERIFY_IDENTITY`. A Unix socket never uses TLS. MySQL asks the client for a certificate of its own; the client has none and sends an empty one, which the server takes unless the user was made with `REQUIRE X509`. A certificate that fails is `error.Certificate`.

#### Transactions, pools and cancels.
`db.transaction(f)` runs `f` between `START TRANSACTION` and `COMMIT`, and rolls back when `f` returns an error. A `transaction` inside `f`, or inside a transaction that `exec('START TRANSACTION')` opened, is a savepoint:
```cy
id := db.transaction(fn(tx &&mysql.Conn) -> !int:
    _ = tx.exec('INSERT INTO orders(total) VALUES (?)', {.int(30)})!
    id := tx.last_insert_id()
    _ = tx.exec('UPDATE stock SET n = n - 1 WHERE item = ?', {.int(7)})!
    return id)!
```
Unlike in PostgreSQL, a statement that the server refused does not abort the transaction: `f` may handle its error and go on. A deadlock (1213) is the exception: the server rolls back all of it, and the client takes the transaction as ended even when `f` handled the error. A statement that commits by itself, such as `CREATE TABLE`, also ends it. When the transaction ended before its `COMMIT`, `transaction` is `error.Server` with the number 0 and a message that says so, since the work of `f` may not be one whole. A fiber that is cancelled in `f` leaves the transaction on the server, so the next call on the connection is `error.Closed`.

`mysql.pool(url, opts)` lends connections to the fibers of a thread, as `pg.pool` does: `p.get()` gives a `Conn` that goes back when it goes out of scope, waits up to `PoolOptions.wait` for one, then is `error.Exhausted`. A connection in a transaction, with autocommit other than at its login (`SET autocommit=0`), broken or left by a cancelled fiber goes back closed. `SET`, user variables, temporary tables, `LOCK TABLES` and `GET_LOCK` stay on a connection for the next fiber, so undo them before the `Conn` goes out of scope.

`db.cancel_key()` gives a value with which `mysql.cancel(key)` logs in again and sends `KILL QUERY` with the id of the connection. The statement then fails with 1317 (a `SLEEP` returns 1 instead), and the connection goes on. The key holds the login of the connection, the password too; it prints as `CancelKey(id)`, and a `Config` prints its password as `***`. `mysql.cancel(key)` waits at most 10 seconds and `mysql.cancel(key, timeout)` at most `timeout`, for the new connection, its login and the `KILL QUERY`. The new login counts against `max_connections`, and behind a proxy that spreads logins over several servers it may reach another one, where the id names another connection.

`LOAD DATA LOCAL INFILE` is refused: the client does not offer local files, and a server that asks for one anyway gets an empty file and answers with an error. A connection that broke (`error.Protocol` or an error of the socket) is `error.Closed` for every call after it. WebAssembly has no sockets: `connect` is `error.Unsupported`.

### SQLite.
The `sqlite` module is SQLite 3.55, built into Cyber from its amalgamation, so nothing is installed and every system has the same version (Python's `sqlite3`, Bun's `bun:sqlite`, Rust's `rusqlite` with `bundled`). Its API is that of `postgres` and `mysql`: `open` gives a `Conn`, `exec` runs a statement, and `query` reads rows into a struct, a single column type, a `sqlite.Value` or a `sqlite.Row`.
```cy
use sqlite

db := sqlite.open(':memory:')!
_ = db.exec('CREATE TABLE users(id INTEGER PRIMARY KEY, name TEXT NOT NULL UNIQUE, age INTEGER)')!
_ = db.exec('INSERT INTO users(name, age) VALUES (?, ?)', {.str('ann'), .int(31)})!
_ = db.exec('INSERT INTO users(name, age) VALUES ($2, $1)', {.int(40), .str('bob')})!
print(db.last_insert_id())                                      --> 2

type User:
    id   int
    name str
    age  ?int

for db.query(User, 'SELECT id, name, age FROM users ORDER BY id')! |u|:
    print('%{u.id} %{u.name}')                                  --> 1 ann
                                                                --> 2 bob
print(db.query_one(int, 'SELECT count(*) FROM users')!)        --> 2
```
- `sqlite.open(path)` opens a database file, or makes it. `':memory:'` is a database in memory that ends with the connection, and a `file:` URI takes SQLite's parameters (`file:app.db?mode=ro`). `sqlite.open(path, {readonly: true})`, `{create: false}` and `&&why` for the `ServerError` of a failure.
- The arguments are `sqlite.Param` values (`.null`, `.bool`, `.int`, `.float`, `.str`, `.bytes`). `?` takes the next one and `$1`, `$2`, ... one by its number, so SQL written for `postgres` runs as it is. A named placeholder (`:x`), a mix of `?` and numbered ones, and a number of arguments other than that of the placeholders are `error.Server`, before the statement runs. A statement with arguments, and every `query`, is one statement; `exec(sql)` without arguments runs each statement of a schema, and those before one that fails stay done. `exec` returns the rows that the statement changed, without those of triggers and cascades.
- SQLite keeps a type with each value, and a column converts only from its own: `int` from an integer, `float` from a number, `bool` from 0 or 1, `str` from text and `[]byte` from a blob. Anything else is `error.Type` with a message such as 'Column `name` is text, not a `int`.'. A `?T` field takes NULL as `none`. `sqlite.Value` and `Row` keep any value as it is.
- A refused statement is `error.Server`. `db.last_error()` gives a `sqlite.ServerError` with the extended `code` (2067 for a duplicate key, 787 for a foreign key, 1 for a syntax error; `code && 0xff` is the primary code), the `message`, and the `offset` in the SQL of a syntax error. `text()` is 'UNIQUE constraint failed: users.name (2067)'.
- `Options.foreign_keys` turns on the checks of `REFERENCES`, which SQLite leaves off by default. `Options.busy_timeout` (5 s) is how long a statement waits for a lock that another connection holds before it is `error.Busy` (code 5); `none` does not wait.
- `db.transaction(f)` runs `f` between `BEGIN IMMEDIATE` and `COMMIT` and rolls back when `f` returns an error; inside, it is a savepoint. `IMMEDIATE` takes the write lock at the start, so that waiting for another writer follows `busy_timeout` (a read-only connection uses `BEGIN`). As in MySQL and unlike in PostgreSQL, a failed statement does not end the transaction, so `f` may handle it and go on. A transaction that SQLite rolled back by itself, or that `f` ended, is `error.Server`, and a `COMMIT` that fails, as for a deferred foreign key, is rolled back.
- `sqlite.pool(path)` lends connections to the fibers of a thread, and a pool sent to another thread is a new one there, as with `postgres.pool`. It needs a file: `':memory:'` is `error.InvalidArgument`, since each connection would have its own database.
- A call runs to its end on the thread and does not let other fibers run while it waits for the disk or a lock. One process writes at a time: a server that writes from many handlers keeps its statements short and opens the database with `{wal: true}`, so that readers do not wait for the writer. A backend of many processes is better served by `postgres`.
- SQLite is built with `SQLITE_THREADSAFE=2` (a connection is used by one thread at a time), without loading extensions from files, without strings in double quotes as identifiers, and with FTS5, R*Tree and the math functions. It adds about 1.4 MB to the program. The wasm build has no SQLite: `open` is `error.Server`.

`{wal: true}` puts the database in WAL mode (`PRAGMA journal_mode = WAL`). The mode stays in the file, which gets a `-wal` and a `-shm` file next to it, so keep the three together. The connection also gets `PRAGMA synchronous = NORMAL`, the usual pair: a power loss can cost the last commits, but the database stays whole. That is a setting of the connection, so open each connection with `{wal: true}` (a pool does this for each of its connections). A database that cannot use WAL, such as one in memory, is `error.Server`. WAL does not work on a network file system.

A database in WAL mode can be copied to S3 or another store as it changes with [Litestream](https://litestream.io), a process of its own next to the program. The program needs no change besides `{wal: true}`; it should not run `PRAGMA wal_checkpoint(TRUNCATE)` itself, and the default `busy_timeout` of 5 s covers the moments in which Litestream holds a lock. A systemd unit restores the database when the disk is new, then runs the program under Litestream:
```ini
# /etc/systemd/system/app.service
[Service]
User=app
ExecStartPre=/usr/local/bin/litestream restore -if-db-not-exists -if-replica-exists /srv/app/app.db
ExecStart=/usr/local/bin/litestream replicate -exec "/usr/local/bin/cyber /srv/app/main.cy"
# LITESTREAM_ACCESS_KEY_ID and LITESTREAM_SECRET_ACCESS_KEY, in a file that only root reads
EnvironmentFile=/etc/app/env
Restart=always
```
```yaml
# /etc/litestream.yml, for Litestream 0.5 (0.3 takes a list `replicas:`)
dbs:
  - path: /srv/app/app.db
    replica:
      url: s3://my-bucket/app
```
With `-exec`, Litestream runs the program as its child and ends when the program ends. For a copy now and then without Litestream, `db.exec('VACUUM INTO ?', {.str(path)})!` writes a consistent copy while the program runs. A file that is already at `path` is `error.Server`, so put the date in the name, and it cannot run inside a transaction.

### TLS sessions.
The `tls` module is a TLS 1.3 and 1.2 client that works on bytes, with the TLS of Zig's standard library. It owns no socket: the program sends what the session gives and gives it what comes. So a fiber waits for its own socket as it does without TLS, and a protocol that starts in clear text can turn private midway, as PostgreSQL does after `SSLRequest`. [`postgres`](#tls) uses it; [`http`](#http-requests) has its own HTTPS.
```cy
use net
use tls

fn main() -> !void:
    sock := net.connect('example.com', 443)!
    s := tls.client('example.com', {})!
    var got []byte = {}
    buf := []byte(16384, 0)
    while:
        step := s.handshake(got)!
        sock.write(step.out)!
        if step.done:
            break
        got = buf[0..sock.read(buf)!]
    sock.write(s.encrypt('GET / HTTP/1.1\r\nHost: example.com\r\nConnection: close\r\n\r\n'.to_bytes())!)!
    -- The first records may hold no data, such as the tickets of TLS 1.3.
    var plain tls.Plain = s.decrypt({})!
    while plain.data.len() == 0 and !plain.closed:
        plain = s.decrypt(buf[0..sock.read(buf)!])!
    print(str(plain.data).split('\r\n')[0])          --> HTTP/1.1 200 OK
```
`tls.client(host, opts)` checks the chain of certificates up to a trusted root and the host name (`verify: .full`). `.ca` checks the chain only, and `.none` nothing. `opts.roots` is PEM text of the roots to trust instead of the system's, which load once at the first session that needs them. `decrypt` keeps the bytes of a record that is not whole yet for the next call, and `decrypt({})` gives records that came with the end of the handshake. `s.close()` gives the close_notify alert to send last. A certificate that fails or is malformed, or an issuer that is not a CA, is `error.Certificate`, an alert of the server `error.Alert` (`s.last_error()` is then such as `TlsAlert(handshake_failure)`), and bytes that are not TLS `error.Protocol`; `s.last_error()` names the cause. After an error the session takes nothing more. The name of `client` goes in SNI with every `verify`, except an IP address. There are no client certificates: a server that asks for one, as MySQL does, gets an empty Certificate message, which it takes unless it requires one. There is no session resumption and no ALPN. WebAssembly has no TLS: `client` is `error.Unsupported`.

### Number arrays.
The `numeric` module has arrays of numbers in one or two dimensions, for statistics and other work on many numbers (Python's `numpy`, Rust's `ndarray`). Where `math` works on one number, `numeric` works on many at once. An operation on a whole array runs in native code, many times faster than a loop over a `[]float`:
```cy
use numeric

trips := numeric.matrix({{1.2, 5200}, {3.4, 7900}, {2.0, 6100}})    -- km, fare
km := trips[.., 0]
fares := trips[.., 1]
print(fares / km)                      --> [4333.33  2323.53  3050.0]
print(trips.mean({axis: 0}))           --> [2.2  6400.0]
print(fares.sum())                     --> 19200.0
```
- `numeric.Vector` has one dimension and `numeric.Matrix` has two. They are names of `numeric.NdArray[float, 1]` and `numeric.NdArray[float, 2]`. The number of dimensions is part of the type, so `m[1]` on a matrix is a compile error: write `m[1, ..]` for a row.
- Make one with `numeric.vector`, `numeric.matrix`, `numeric.zeros`, `numeric.ones`, `numeric.full`, `numeric.range`, `numeric.linspace` or `numeric.identity`. A literal works where the type is known: `var m numeric.Matrix = {{1, 2}, {3, 4}}`.
- An index with a range is a view that shares the numbers: `m[1, ..]` is a row, `m[.., 0]` a column, `m[0..2, 1..]` a block. `m.t()`, `reshape` and `b := a` share them too. A write to a view changes the original. `a.copy()` has its own numbers.
- `+ - * / **` work element by element on two arrays of the same shape, or on an array and a number on either side. `+= -= *= /=` change the array in place, also through a view: `m[.., 1] += 10`. Different shapes panic with 'Cannot add arrays of shapes [2, 3] and [3, 2].'
- `{axis: 0}` goes down the rows and gives a number for each column. `{axis: 1}` gives one for each row.
- `sum`, `mean`, `min`, `max`, `variance`, `std`, `median` and `quantile(p)` take all numbers or an axis. `std` and `variance` are of a sample, with `n - 1` below, unless `{ddof: 0}` says otherwise (for a matrix together with an axis).
- A comparison gives a mask, an array of `bool`. `v[v > 1]` picks numbers, `v[v < 0] = 0` changes them, `m.filter_rows(m[.., 0] > 1)` picks rows, and `numeric.where(mask, a, b)` chooses between two. Join masks with `both`, `either` and `negate`. `==` gives a mask too, so two arrays are the same when `a.equal(b)`.
- NaN stands for a missing number. It spreads through every operation, unless `drop_nan`, `fill_nan(x)` or `{axis: 0, skip_nan: true}` leaves it out.

```cy
use numeric

m := numeric.zeros(2, 3)
m[0, ..] = 1
m[.., 2] = numeric.vector({7, 8})
print(m)
--> [1.0  1.0  7.0]
--> [0.0  0.0  8.0]
```

```cy
use numeric

fares := numeric.vector({5200, 7900, 6100, 31000})
print(fares.median())                       --> 7000.0
usual := fares[fares < fares.quantile(0.9)]
print(usual)                                --> [5200.0  7900.0  6100.0]
print((usual - usual.mean()) / usual.std()) --> [-0.872872  1.09109  -0.218218]
```

`*` multiplies the numbers at the same place. `v.dot(w)` is the sum of those products, and `matmul` is the product of a matrix with a matrix or a vector:
```cy
use numeric

prices := numeric.matrix({{1200, 800}, {1500, 700}})
amounts := numeric.vector({2, 3})
print(prices.matmul(amounts))     --> [4800.0  5100.0]
print(prices.row(0).dot(amounts)) --> 4800.0
```

`take` picks numbers by a list of indexes, in the order of the list. `take_rows` and `take_cols` do it for a matrix. With `argsort`, which gives the indexes in sorted order, they put a whole table in the order of one column:
```cy
use numeric

prices := numeric.vector({5200, 7900, 3100, 8800})
print(prices.take({3, 0, 3}))        --> [8800.0  5200.0  8800.0]

-- price, amount
table := numeric.matrix({{5200, 3}, {7900, 1}, {3100, 9}, {8800, 2}})
dear_first := (-table[.., 0]).argsort()
print(table.take_rows(dear_first[..2]))
--> [8800.0  2.0]
--> [7900.0  1.0]
```

The elements are `float` unless you say otherwise. `int` keeps counts and ids exact, and `f32` takes half the memory with about 7 digits. Name the type first, as in `numeric.vector(int, xs)`, `numeric.matrix(int, rows)`, `numeric.zeros(int, n)`, `ones` and `full`, or convert with `a.to(int)`, as in `numeric.range(0..n).to(int)`. The types are `numeric.IntVector`, `numeric.IntMatrix`, `numeric.F32Vector` and `numeric.F32Matrix`:
```cy
use numeric

counts := numeric.vector(int, {7, 2, 9})
print(counts * 2)                    --> [14  4  18]
print(counts / 2)                    --> [3  1  4]
print(counts.sum())                  --> 18
print(counts.to(float) / 2)          --> [3.5  1.0  4.5]
print((counts > 5).to(int))          --> [1  0  1]
```
- An `int` array calculates like one `int`: `/` drops the fraction, and it panics with 'Integer overflow.' and 'Division by zero.' NumPy wraps around on an overflow and gives floats for `/`.
- Two arrays of different types do not mix, and neither do an `int` array and a `float`. Convert one side: `counts.to(float) * 1.5`. A number next to an `f32` array takes the type `f32`.
- `mean`, `std`, `variance`, `median` and `quantile` of any type are `float`. The `sum` of `f32` numbers is a `float` too. `matmul`, `dot`, `histogram`, `stack_rows`, `stack_cols`, `sqrt`, `exp`, `ln`, `round`, `floor`, `ceil` and `close_to` are for `float` arrays only.
- `to(int)` drops the fraction, and panics for NaN and for a number that does not fit.

A table of text, as `csv.parse` gives it, becomes a matrix with `from_rows`. `cols` picks columns by their index and `blank` is the number for an empty cell. A cell that is not a number is `error.Type`, and `numeric.Diag` tells the row, the cell and the reason. `sub_row(v)` and its like take a vector with a number for each column, and `sub_col(v)` one with a number for each row:
```cy
use math
use numeric

rows := {{'Seoul', '1', '5200'}, {'Busan', '3', '7900'}, {'Daegu', '', '6100'}}
m := numeric.from_rows(rows, {cols: {1, 2}, blank: math.nan})!
means := m.mean({axis: 0, skip_nan: true})
print(means)            --> [2.0  6400.0]
print(m.sub_row(means))
--> [-1.0  -1200.0]
--> [ 1.0   1500.0]
--> [ nan   -300.0]
print(m[.., 1].histogram(3).counts) --> {1, 1, 1}
```

### Compression.
The `compress` module packs and unpacks data in memory. It does gzip, zlib and raw deflate both ways, and unpacks zstd and xz (Python's `gzip` and `zlib`, Node's `zlib.gzipSync`, Bun's `Bun.gzipSync`).

`compress.gzip(data)` and `compress.gunzip(data)` are the common pair. `compress.pack(format, data, level)` writes a `compress.Format` at a level from 1 (fastest) to 9 (smallest), and `compress.unpack(format, data)` reads one. `compress.unpack(data)` finds the format from the first bytes (`compress.detect`), so a script reads `.gz`, `.zst` and `.xz` files alike:
```cy
use compress
use os

packed := compress.gzip('hello hello hello')
print(str(compress.gunzip(packed)!))                 --> hello hello hello

for os.read_dir('logs')! |e|:
    data := os.read_file_bytes('logs/' + e.name)!
    text := str(compress.unpack(data) !else data)    -- a plain file as it is
```
- gzip members joined one after another (`cat a.gz b.gz`) unpack to their contents joined, as `gunzip` does.
- Unpacking stops at 1 GiB (`compress.DefaultLimit`) with `error.TooBig`, so a small file that unpacks to far more cannot take all memory. `compress.unpack(format, data, limit)` sets another limit, 0 or more.
- Data that is not in the format, cut short or damaged is `error.Corrupt`. The checksums of gzip and zlib are checked. Those of zstd and xz are not checked yet.
- Zstd and xz cannot be written: `compress.pack(.zstd, ...)` panics. Old `.lzma` files and xz with a BCJ filter (`xz --x86`) are `error.Corrupt`.
- `compress.detect` is a guess from the first bytes. A zlib header is only two bytes, and some text starts with the same two (`x^2`), so read the result of `unpack` rather than trust `detect` alone.

### Archives.
The `archive` module reads and writes tar and zip archives (Python's `tarfile`, `zipfile` and `shutil.unpack_archive`, Go's `archive/tar` and `archive/zip`). It writes `.tar`, `.tar.gz` (`.tgz`) and `.zip`, and it also reads `.tar.zst` and `.tar.xz`. The files go through as streams, so a large archive does not go into memory.

`archive.create(dest, paths)` writes the files and directories of `paths`, and `archive.extract(src, dest)` unpacks an archive into a directory, which is made when it is missing. The format of `create` follows the name of `dest`, and the format that is read is found from the first bytes:
```cy
use archive

archive.create('backup.tar.gz', {'notes', 'config.toml'})!
archive.extract('backup.tar.gz', 'restore')!

for archive.list('backup.tar.gz')! |e|:
    print('%{e.kind} %{e.name} %{e.size}')
```
`archive.open(src)` reads the entries one at a time, and `archive.writer(dest)` adds them one at a time:
```cy
use archive

r := archive.open('site.zip')!
while r.next()! |e|:
    if e.name == 'VERSION':
        print(str(r.read()!))

w := archive.writer('release.zip')!
w.add_path('build/app', 'app')!
w.add_bytes('VERSION', '1.4.0\n')!
w.finish()!
```
- `extract` refuses what would reach outside its directory with `error.UnsafePath`: an absolute name, a drive (`C:`), a `..` part, a directory of the path that is a link, and a link whose target is outside. A file or link that is already at the path of an entry is replaced, not followed.
- `extract` holds the files of the archive to 4 GiB and 100000 entries (`error.TooBig`), so that a small archive cannot fill the disk. `archive.ExtractOptions` sets other limits, and `links: .skip` skips every link.
- A file keeps its permission bits and its modification time. setuid, setgid and sticky are dropped, and its owner can always read and write it. Owners are not set. Devices and FIFOs are skipped.
- A hard link of a tar copies a file that was unpacked before it. Links are skipped on Windows.
- A damaged archive, a wrong checksum and a file that is not the size that its entry says are `error.InvalidArchive`. zip64 (past 4 GiB or 65534 entries) and encrypted zip entries are `error.Unsupported`; an encrypted entry fails when it is read, so `list` still works.
- xz unpacks a whole block at a time, and a block past 1 GiB is `error.TooBig`. `xz` without `-T` writes one block for the whole file, so pack a large `.tar.xz` with `xz -T0`, or use gzip or zstd.
- On Windows a name with `:`, a reserved name such as `CON` or `NUL`, or a part that ends with `.` or a space is `error.UnsafePath` too.
- `create` adds a directory with what is under it, in the order of the names. `archive.CreateOptions` has `base`, a directory that the paths are relative to, and `mtime`, one time for every entry, so that the same files give the same archive. A tar keeps links as links, and a zip holds the file that a link points to, and skips a link to nothing.
- A `Writer` that goes away before `finish` removes its file, and so does a `create` that fails. After an `add_*` that failed while it wrote, the `Writer` returns that error again, so a broken archive is never finished.

### Regular expressions.
The `regex` module searches text with regular expressions. Matching never backtracks: a search takes time linear in the length of the input, whatever the pattern. The syntax is a subset of the syntax of the Rust `regex` crate, which is also the default syntax of [ripgrep](https://github.com/BurntSushi/ripgrep). A pattern that compiles here matches what it matches there:
```cy
use regex

re := regex.compile(`(?P<key>\w+)=(\d+)`)!
line := 'retries=3 timeout=250'

print(re.is_match(line))                --> true
print(re.find(line).?.text)             --> retries=3
for re.find_all(line) |m|:
    print('%{m.start}..%{m.end} %{m.text}')
--> 0..9 retries=3
--> 10..21 timeout=250

for re.captures_all(line) |c|:
    print('%{c['key']} is %{c[2]}')
--> retries is 3
--> timeout is 250

print(re.replace_all(line, '$2=$key'))  --> 3=retries 250=timeout
print(regex.compile(`[,;]\s*`)!.split('a, b;c'))   --> {'a', 'b', 'c'}
```
Write patterns as raw strings (backticks) so that `\d` needs no second backslash.

`find` returns a `?regex.Match` with `start`, `end` (byte offsets) and `text`. `captures` returns a `?regex.Captures` with the groups of the match. `c[0]` is the whole match, and `c[1]` and `c['name']` are the text of a group. That text is `''` when the group did not take part in the match. To tell such a group from an empty one, use `c.get(1)` and `c.get('name')`, which return a `?Match`.

`find` and `captures` take a second argument, the byte offset where the search starts.

`find_all` and `captures_all` return every match from left to right. Matches do not overlap. An empty match that touches the end of the match before it is left out (`a*` on `baaac` matches at 0, 1..4 and 5).

`replace` replaces the first match and `replace_all` every match. The replacement can refer to the groups:
* `$1` and `${1}` stand for a group by number.
* `$name` and `${name}` stand for a group by name.
* `$$` stands for a dollar sign.

A name takes the longest run of letters, digits and `_`. Write `${1}a`, because `$1a` is the group named `1a`. A group that does not exist gives nothing.

`replace` and `replace_all` also take a function of the groups in place of the replacement. It is called once for each match, from left to right. The text that it returns goes in as it is: `$` has no meaning in it. A closure works too:
```cy
re := regex.compile(`(?P<key>\w+)=(\d+)`)!
print(re.replace_all('a=1 b=22', |c| c['key'].upper() + ':' + c[2]))   --> A:1 B:22
```
A closure sees the locals around it, so you can fill a template for each file before a pattern uses it. `examples/bulk_rename.cy` turns each run of `#` into the number of the file, as wide as the run. The groups of the name then fill the rest. A pattern made from a user's text is wrapped in `^(?:...)$` so that it has to match the whole name:
```cy
pattern := `IMG_(\d+)\.JPG`
names := regex.compile('^(?:%{pattern})$')!
hashes := regex.compile(`#+`)!
for {'IMG_0007.JPG', 'IMG_0101.JPG'} |i, name|:
    numbered := hashes.replace_all('trip-###-$1.jpg', |c| str(i + 1).pad_left(c[0].len(), '0'))
    print(names.replace(name, numbered))
--> trip-001-0007.jpg
--> trip-002-0101.jpg
```
`split(s)` returns the pieces between the matches, and `split(s, limit)` returns at most `limit` pieces. `regex.escape(s)` returns a pattern that matches `s` itself.

`re.capture_names()` has an entry for each group, group 0 first, with `''` for a group without a name. It labels the groups of each match:
```cy
re := regex.compile(`(?P<key>\w+)=(\d+)`)!
print(re.capture_names())         --> {'', 'key', ''}
for re.captures_all('a=1 b=22') |c|:
    print('%{c['key']} %{c[2]}')  --> a 1, b 22
```

The syntax:

| | |
|---|---|
| Characters | `a`, `.` (any character but `\n`), `\n \t \r \a \f \v`, `\x7F`, `\x{1F600}`, `é`, `\u{E9}`, `\U0001F600`, `\.` and other escaped punctuation |
| Classes | `[abc]`, `[^abc]`, `[a-z]`, nested `[a[^b]]`, `[a-z&&[^aeiou]]` (intersection), `[a-z--[aeiou]]` (difference), `[a-c~~b-d]` (in one but not both), `[[:alpha:]]`, `[[:^digit:]]` |
| Perl classes | `\d` (digit), `\s` (white space), `\w` (word character), `\D`, `\S`, `\W` |
| Unicode classes | `\pL`, `\p{Lu}`, `\p{Letter}`, `\p{Hangul}`, `\p{Greek}`, `\p{gc=Nd}`, `\p{sc=Latin}`, `\p{Alphabetic}`, `\p{Lowercase}`, `\p{Uppercase}`, `\p{White_Space}`, `\p{Any}`, `\p{ASCII}`, `\p{Assigned}`, and `\P{...}` for the rest |
| Repetition | `*`, `+`, `?`, `{n}`, `{n,}`, `{n,m}`, and the lazy forms `*?`, `+?`, `??`, `{n,m}?` |
| Assertions | `^`, `$`, `\A`, `\z` (start and end of the input), `\b`, `\B`, `\b{start}` (`\<`), `\b{end}` (`\>`), `\b{start-half}`, `\b{end-half}` |
| Groups | `(...)`, `(?:...)` (not captured), `(?P<name>...)`, `(?<name>...)`, `a\|b` (the first alternative that matches wins) |
| Flags | `(?i)` ignore case, `(?m)` `^` and `$` match at line boundaries, `(?s)` `.` matches `\n`, `(?U)` swap greedy and lazy, `(?x)` ignore white space and `#` comments. `(?i:...)` for a group, `(?-i)` to turn off |

Matching is by Unicode code point. `\d`, `\s`, `\w`, `\b` and `(?i)` are Unicode aware, as in ripgrep: `\w+` matches `한글`, and `(?i)k` matches the Kelvin sign. The tables are those of Unicode `regex.unicode_version()`. A byte of the input that is not UTF-8 matches no class, not even `.`, and the search goes on after it.

`$` matches only at the end of the input unless `(?m)` is on. ripgrep searches line by line, but this module searches the whole string, so `\s` and `[^a]` match a line feed.

Some features are not supported, because they need backtracking or are rarely used:
* look-ahead and look-behind
* backreferences (`\1`)
* possessive and atomic groups
* `\Z`
* octal escapes
* the `R` flag
* turning off `u`
* Unicode properties other than general categories, scripts and the ones listed

`regex.compile` returns `error.Syntax` for these and for a malformed pattern. Pass a `regex.Diag` to see why:
```cy
var diag regex.Diag = {}
try:
    re := regex.compile(`(\w+)\s+\1`, &&diag)!
    print(re.is_match('a a'))
else |err|:
    print('%{err} at %{diag.pos}: %{diag.msg}')
--> error.Syntax at 8: Backreferences (`\1`) and octal escapes are not supported: matching never backtracks. Capture both parts and compare them in code. A character by number is `\x41` or `\x{1F600}`.
```
`diag.pos` is a byte offset. To put a caret under that place, count the runes before it. The caret then stands in the right column even when the pattern has letters of several bytes:
```cy
fn compile(pattern str) -> ?regex.Regex:
    var diag regex.Diag = {}
    re := regex.compile(pattern, &&diag) !else:
        eprint(pattern)
        eprint('%{' '.repeat(pattern[..diag.pos].count())}^ %{diag.msg}')
        return none
    return re

_ = compile('세계(b')
--> 세계(b
-->   ^ This group is not closed. Add `)`, or write `\(` to match a parenthesis.
```
The size of a pattern has these limits:
* A program over `regex.MaxInsts` (32768) instructions is `error.TooBig`. A counted repetition is expanded, so `\w{100}` is 100 steps of the program.
* Groups, classes and repetitions nest at most `regex.MaxDepth` (250) deep.
* The number of instructions times the capture slots (two per group, counting group 0) must not be over `regex.MaxSlotTable` (1048576), or `compile` returns `error.TooBig`. A search with captures therefore takes at most 16 MiB. Write `(?:...)` for a group that needs no capture.

One search takes at most the size of the program times the length of the input. A compiled `Regex` does not change, so compile a pattern once and use it for every search.

`regex.compile` returns `regex.Error!Regex`. The error set `regex.Error` has `Syntax` and `TooBig`. A search does not fail. A `switch` on the error needs no `else` when it handles both names, and comparing the error with a name that is not in the set is a compile error. A function that compiles a pattern can declare the set and propagate with `!`:
```cy
type KvError = regex.Error || ParseIntError

fn kv_sum(s str) -> KvError!int:
    re := regex.compile(`(\w+)=(\d+)`)!
    sum := 0
    for re.captures_all(s) |c|:
        sum += int.parse(c[2])!
    return sum
```

`find_all` with an index capture splits text into words and numbers them. This is how a search index records where each word is. `\w+` takes letters of any script, and `lower()` folds the case of all of them. A word that runs into another script without a space, such as Korean `Windows는`, stays one word:
```cy
word := regex.compile(`\w+`)!
for word.find_all('The cat, the CAFÉ.') |i, m|:
    print('%{i} %{m.start} %{m.text.lower()}')
--> 0 0 the
--> 1 4 cat
--> 2 9 the
--> 3 13 café
```
Alternatives with their own groups read input of several forms in one pass. `c.get(i)` is `none` for a group that did not take part, so an `if` with an `else` for each alternative takes the one that matched. In this example, `(?:^|\s)` lets a `-` count only at the start of a word, so the `-` of `e-mail` excludes nothing:
```cy
part := regex.compile(`"([^"]*)"|(?:^|\s)-(\w+)|(\w+)`)!
for part.captures_all('hash "linked list" -tree e-mail') |c|:
    if c.get(1) |quoted|:
        print('phrase: %{quoted.text}')
    else c.get(2) |word|:
        print('without: %{word.text}')
    else:
        print('word: %{c[3]}')
--> word: hash
--> phrase: linked list
--> without: tree
--> word: e
--> word: mail
```

### Parsing expression grammars.
The `peg` module matches text with a parsing expression grammar (PEG): patterns with rules that call each other. Use it for input that a regular expression cannot describe, such as nested brackets, and for a format with several parts that is easier to read as rules. The syntax is that of the `re` module of [LPeg](https://www.inf.puc-rio.br/~roberto/lpeg/re.html):
```cy
use peg

p := peg.compile("""
    list <- '(' item (',' item)* ')'
    item <- {:list: list :} / {:num: %d+ :}
""")!
c := p.parse('(1,(22,3),4)')!

print(c.len())                  --> 3
print(c[0])                     --> 1
print(c['list'])                --> (22,3)
for c.all('num') |n|:
    print('%{n.start}..%{n.end} %{n.text}')
--> 1..2 1
--> 4..6 22
--> 7..8 3
--> 10..11 4
```
A grammar is a list of rules `name <- pattern`, and matching starts at the first rule. A pattern without rules is a grammar too.

Two things differ from a regular expression:
* A choice `a / b` is ordered. When `a` matches, `b` is not tried, so `'a' / 'ab'` never matches `ab`.
* A repetition takes all it can and gives nothing back, so `'a'* 'a'` never matches. To stop a repetition before something, say so with `!`: `(!'"' .)*` takes characters up to a quote.

| | |
|---|---|
| `'text'` `"text"` | The text. The escapes are `\n \r \t \\ \' \" \[ \] \- \^ \xHH \u{H..}` |
| `'text'i` `"text"i` | The text in any case, by the simple case folding of Unicode as `(?i)` in `regex`: `'select'i` matches `SELECT` and `Select`, `'k'i` also the Kelvin sign. The `i` comes right after the quote: `'x' i` and `'x'id` call the rules `i` and `id` |
| `[a-z_]` `[^"]` | One character of the class, or one that is not in it. A class can hold `%d` and the like: `[_%w]` |
| `.` | Any one character |
| `%a %c %d %g %l %p %s %u %w %x` | Letter, control, digit, printable but space, lower case, punctuation, white space, upper case, letter or digit, hex digit. ASCII only. The upper case form is the opposite: `%S` |
| `%nl` | A line feed |
| `name` | The rule `name` |
| `( p )` | A group |
| `p?` `p*` `p+` | Zero or one, zero or more, one or more |
| `p^3` `p^+3` `p^-3` | Exactly 3, at least 3, at most 3 |
| `&p` `!p` | Succeeds when `p` matches, or does not match, here. Takes no input and keeps no captures |
| `p1 p2` | `p1`, then `p2` |
| `p1 / p2` | `p1`, or else `p2` |
| `{ p }` | A capture |
| `{:name: p :}` | A capture with a name |
| `{}` | An empty capture, for its position |
| `=name` | The same text that the last closed capture named `name` matched. A capture inside it with the same name is not seen, as in `re` |
| `p -> 'text'` | A capture with the text `text`. In it, `%0` is what `p` matched, `%1` to `%9` are the captures in `p` and `%%` is a percent sign |
| `{~ p ~}` | A capture with the text that `p` matched, where each capture directly inside it is replaced by its text |
| `-- ...` `# ...` | A comment to the end of the line |

A match is a `peg.Capture`. It has `start` and `end` (byte offsets), `text`, `name` and `kids`, the captures inside it. Captures nest as they are written in the grammar, so the result is a tree. You read it like this:
* `c[0]` is the text of the first capture directly inside `c`.
* `c['name']` is the text of the first capture with that name at any depth, or `''` when there is none.
* `c.get('name')` returns that capture as a `?Capture`.
* `c.all('name')` returns every capture with that name in the order of the input.
* `c.len()` is the number of captures directly inside.

These methods match a text:
* `parse(s)` matches all of `s`.
* `match(s)` matches at the start of `s` and does not have to reach the end. `match(s, start)` matches at a byte offset.
* `find(s)` returns the first place where the grammar matches.
* `find_all(s)` returns every match from left to right, without overlaps.

`replace`, `replace_all` and `split` work as in `regex`. In the replacement, `$0` is the match, `$1` is its first capture, and `$name` or `${name}` is the first capture with that name. A function in place of the replacement gets the `peg.Capture` of each match and returns its text: `kv.replace_all(line, |c| c['key'].upper())`.
```cy
kv := peg.compile(`{:key: [_%w]+ :} '=' {:val: %d+ :}`)!
line := 'set retries=3 timeout=250'

print(kv.match(line) == none)             --> true
print(kv.find(line).?['key'])             --> retries
for kv.find_all(line) |m|:
    print('%{m['key']} is %{m['val']}')
--> retries is 3
--> timeout is 250
print(kv.replace_all(line, '$val=$key'))  --> set 3=retries 250=timeout

-- The quote that closes is the quote that opened.
quoted := peg.compile(`{:q: ['"] :} { (!=q .)* } =q`)!
print(quoted.match(`'it is "so"' he said`).?[1])   --> it is "so"

-- A substitution capture rewrites what it matches.
csv := peg.compile("""
    row   <- {~ field (',' -> ';' field)* ~}
    field <- '"' [^"]* '"' / [^,]*
""")!
print(csv.match('a,"b,c",d').?[0])        --> a;"b,c";d
```
To evaluate the tree of named captures, write a function that looks at `name` and calls itself on `kids`. The match itself is the root, without a name, and its first kid is the capture of the first rule:
```cy
sum := peg.compile("""
    sum  <- {:sum: term ('+' term)* :}
    term <- {:num: %d+ :} / '(' sum ')'
""")!

fn value(c &peg.Capture) -> int:
    switch c.name:
        case 'num': return int.parse(c.text) !else 0
        case 'sum':
            total := 0
            for c.kids |&k|:
                total += value(k)
            return total
        else: return 0

m := sum.parse('1+(20+300)+4')!
print(value(&m.kids[0]))   --> 325
```

A capture around an optional part is a kid even when the part matched nothing, with the text `''`. So the parts of a match keep their places, and a function can read them by position:
```cy
use peg

slice := peg.compile("""'[' {:from: %d* :} ':' {:to: %d* :} ']'""")!
m := slice.parse('[:7]')!
print(m.len())                  --> 2
print('[%{m[0]}] [%{m[1]}]')    --> [] [7]
```
For a language with operators, write one rule for each level of precedence, from the loosest to the tightest, and make each rule a named capture. `a or b and c` then parses as an `or` with two kids, and the second is an `and` with two. An operand without an operator gives a level with one kid, and the function that walks the tree takes such a level as its kid (`examples/json_query.cy`, a small `jq`). `!w` keeps a word operator from matching the start of a longer name, as `or` in `orb`:
```
or  <- {:or: and (s 'or' !w s and)* :}
and <- {:and: cmp (s 'and' !w s cmp)* :}
w   <- [_%w]
```
Two choices that start with the same long part read it twice when the first fails, and in a nested filter that doubles the work at each level. Read the shared part once and choose after it: `.[f]` and `.[a:b]` are one rule, which has one kid for `.[f]` and two for `.[a:b]`:
```
part <- {:part: {:from: pipe? :} s (':' s {:to: pipe? :} s)? ']' :}
```
When `parse` fails it returns `error.NoMatch`. Pass a `peg.Diag` to see the farthest place that the match reached and what the grammar could have matched there:
```cy
var diag peg.Diag = {}
try:
    _ = p.parse('(1,(22,),4)', &&diag)!
else |err|:
    print('%{err} at %{diag.pos}: %{diag.msg}')
--> error.NoMatch at 7: Expected `'('` or `%d` at line 1, column 8, found `)`.
```
`diag.line` and `diag.col` start at 1, and `diag.expected` has the expected patterns as they are written in the grammar.

`peg.compile(grammar, &&diag)` fills the same `Diag` for a grammar that does not compile (`error.Syntax`). A grammar is checked when it is compiled, and these are errors:
* A rule that is not defined.
* A repetition of something that can match nothing (`('a'?)*`).
* A left recursive rule, that is, a rule that calls itself before it takes any input (`expr <- expr '+' num`). Write it as a loop: `expr <- num ('+' num)*`.

Matching is by Unicode code point: `.` and `[가-힣]` take a whole character. Offsets are in bytes. A byte of the input that is not UTF-8 is one character for `.` and for a negated class.

The syntax is a subset of LPeg's `re` with the same meaning, with these differences:
* Strings and classes have escapes.
* `'text'i` ignores case.
* A named capture is a node of the result.
* `=name` matches the whole text of the capture.
* What calls a Lua function (`p -> name`, `p => name`) or builds a table (`{| p |}`) is not supported.

In a class, a `%` name goes on to the last letter, as in `re`: write `[_%w]`, not `[%w_]`.

A grammar backtracks, so the time of a match has no bound as it has for `regex`. A grammar can take time that grows fast with the length of the input.

A match keeps a stack of open rule calls and choices. For input that nests very deep, the stack can grow over `peg.MaxStack` (100000) entries, and `parse` then returns `error.TooDeep`. For a match with more than `peg.MaxCaptures` (1000000) captures, `parse` returns `error.TooBig`. The other functions, such as `find_all`, panic in these cases. A call at the end of the last choice of a rule takes no stack: `tail <- !. / . tail` runs over any length of input.

A grammar over `peg.MaxInsts` (65536) instructions is `error.TooBig` (`p^100` takes 100 times the instructions of `p`). Patterns nest at most `peg.MaxDepth` (250) deep. A compiled `Peg` does not change, so compile a grammar once and use it for every match.

Compiling and parsing have separate error sets. `peg.compile` returns `peg.Error!Peg`, with `Syntax` and `TooBig`. `Peg.parse` returns `peg.ParseError!Capture`, with `NoMatch`, `TooDeep` and `TooBig`. A function that does both declares the union:
```cy
fn count_nums(grammar str, s str) -> (peg.Error || peg.ParseError)!int:
    c := peg.compile(grammar)!.parse(s)!
    return c.all('num').len()

try:
    print(count_nums(`{:num: %d+ :}`, 'x')!)
else |err|:
    switch err:
        case .Syntax, .TooBig:
            print('grammar')
        case .NoMatch, .TooDeep:
            print('input')
--> input
```

### Paths.
The `path` module reads and builds path strings with `/` as the separator. It does not look at the file system, so an embedding host that refuses `os` can still allow it. It works like Go's `path` package: a Windows path with `\` is not split, except by `relative` on Windows.
```cy
use path

p := path.join('src', 'std/path.cy')   --> 'src/std/path.cy'
path.base(p)                           --> 'path.cy'
path.dir(p)                            --> 'src/std'
path.ext(p)                            --> '.cy'
path.stem(p)                           --> 'path'
path.normalize('a//b/./../c/')         --> 'a/c'
path.is_absolute('/usr/bin')           --> true
```
- `join(a, b)` and `join(parts)` skip empty parts and normalize the result. A part that starts with `/` does not drop the parts before it: `path.join('a', '/b')` is `'a/b'`.
- `normalize` removes empty and `.` parts, removes a `..` together with the part before it, and removes a trailing `/`. A `..` at the start of a relative path stays (`'../a'`), and `'/..'` is `'/'`. An empty path is `'.'`.
- `base` and `dir` ignore a trailing `/`: `base('a/b/')` is `'b'` and `dir('a/b/')` is `'a'`. A path without `/` has the `dir` `'.'`.
- `ext` is the end of the last part from its last `.`, with the `.`. A name that only starts with a `.` (`'.bashrc'`) has no extension. `stem` is the last part without `ext`.
- `relative(base, target)` is the path from the directory `base` to `target`, like Go's `filepath.Rel` and Node's `path.relative`: `path.relative('a/b', 'a/c/d')` is `'../c/d'`. When both are the same place, it is `'.'`. It is `none` when one path is absolute and the other is not, or when `base` climbs out with `..` past the start of `target`. On Windows it reads `\` as `/`, as `glob` does, so a directory of `os.make_temp_dir` (`C:\a`) fits a path of `glob.glob` (`C:/a/b.cy`). `C:/` and `//server/share` are roots there, and paths with two different roots give `none`.

`os.baseName` and `os.dirname` were removed. Use `path.base` and `path.dir`.

### Globs.
The `glob` module finds files by a pattern of their paths, as a shell does. `glob.glob(pattern)` returns the paths of the files and directories that fit, sorted. It is like Python's `glob.glob(recursive=True)`, Node's `fs.glob` and Bun's `Glob.scan`. `glob.match(pattern, name)` tells whether a path fits, by the strings only:
```cy
use glob

for glob.glob('src/**/*.{cy,zig}') |file|:
    lines += os.read_file(file)!.lines().len()

glob.match('src/**/*.{cy,zig}', 'src/std/os.zig')   --> true
glob.match('*', '.env')                             --> false
```
- `*` is any run of characters but `/`, and `?` one character but `/`.
- `[a-z]` is one character of a set, and `[!a-z]` or `[^a-z]` is one that is not in it. A `]` right after the `[` is in the set. There is no `\` inside the brackets.
- `{cy,zig}` is one of the choices, and a choice can hold the other forms. Braces without a comma (`{a}`) and a `[` or `{` without its end are plain text. `glob.expand_braces(pattern)` writes the choices out.
- `**` as a whole part is any number of directories, including none. At the end (`logs/**`) it gives everything below, including files, and `logs` itself.
- `\` makes the next character plain: `\*` is a `*`. On Windows `\` is a `/` instead, as in Python. `[*]` is a plain `*` and `[{]` a plain `{` on every system. `glob.match_name`, which reads one name, keeps `\` as an escape on Windows too.
- `/` separates the parts of a pattern, on Windows too, and the paths that `glob.glob` gives there have `/`. `C:/` is a root on Windows. `C:` without a `/` and UNC paths (`//server/share`) are not roots.
- A wildcard does not match a `.` at the start of a name, so `*` leaves out hidden files as `ls` and bash do. Write the `.` to match them (`.*`, `**/.env`).

A relative pattern reads from the current directory and gives relative paths. A pattern that ends with `/` gives directories only, with the `/`. A pattern that fits nothing gives `{}`, not an error.

`**` does not go into hidden directories. It does not follow links to directories either, so it does not loop. Bash and Node's `fs.glob` do the same, but Python's `glob` follows links. A link that points nowhere is found by its name. A directory that cannot be read is skipped.

### Math.
The `math` module has three groups of names:
* the functions of C's `math.h` for `float` (`sqrt`, `sin`, `cos`, `atan2`, `exp`, `ln`, `log10`, `round`, `floor`, `ceil`, `abs`, `hypot` and more)
* the constants `pi`, `e`, `inf` and `nan`
* tests for the values that are not numbers

```cy
use math

print(math.hypot(3, 4))                     --> 5.0
print(math.rad_to_deg(math.atan2(1, 1)))    --> 45.0
print(math.sin(math.pi / 2))                --> 1.0
print(math.is_nan(math.nan))                --> true
print(math.is_finite(1.0 / 0.0))            --> false
```
Use `math.inf` to start a search for the least value. Use `math.nan` as a default that a later check rejects:
```cy
best := math.inf
for points |p|:
    best = math.min(best, dist(p))

x := float.parse(text) !else math.nan
if !math.is_finite(x):
    eprint('`%{text}` is not a number.')
```
This computes the haversine distance between two points on a sphere, and the compass point of a bearing:
```cy
h := math.sin(dlat / 2) ** 2 + math.cos(lat1) * math.cos(lat2) * math.sin(dlon / 2) ** 2
km := 2 * EarthRadiusKm * math.asin(math.sqrt(h))
deg := math.rad_to_deg(math.atan2(y, x))
print(Compass[int(math.round(deg / 45)) % 8])
```

### Dates and times.
The `time` module has four types for points and lengths of time:
* A `Time` is an instant.
* A `DateTime` is an instant seen at a UTC offset or in a time zone.
* A `Date` is a calendar day.
* A `Duration` is a length of time.

An offset is an `int`, the minutes east of UTC: `+09:00` is `540` and `-03:30` is `-210`.
```cy
use time

dt := time.parse('2026-11-15T10:22:03.5+09:00')!
print(dt.utc().format())                 --> 2026-11-15T01:22:03.5Z
print(dt.format('%d %b %Y %H:%M')!)      --> 15 Nov 2026 10:22
print(dt.year())                         --> 2026
print(dt.weekday())                      --> Weekday.sunday
print(dt.offset())                       --> 540
print(dt.to_offset(330)!.format())       --> 2026-11-15T06:52:03.5+05:30
print(dt.add_months(3)!.format())        --> 2027-02-15T10:22:03.5+09:00
```
The four types are `Display`: `print(x)`, `str(x)` and `'%{x}'` give the text of `format()`, so `'due %{day}'` reads `due 2026-03-16` and a `Duration` reads `1h30m`.

A value always says which instant it is. There is no date and time without an offset, and nothing uses the time zone of the system unless the script asks for it with `time.local()`.

The calendar is the proleptic Gregorian one, with years 1 to 9999. Leap seconds are not counted, as in Unix time, and a `:60` in a text reads as `:59`.

`time.now()` returns the `Time` of the system clock. Instants compare with `<`, `<=`, `>`, `>=` and `==`, and their difference is a `Duration`. The times of a file in `os.FileInfo` are Unix seconds and nanoseconds, and `time.unix` turns them into a `Time`:
```cy
use os
use time

fn mtime(path str) -> !time.Time:
    info := os.file_info(path)!
    return time.unix(info.mtime_sec, info.mtime_nsec)

a := mtime('build.zig')!
b := mtime('zig-out/bin/cyber')!
if a > b:
    print('the build is out of date')
if time.now() - b > time.hours(24):
    print('built more than a day ago')
```
The system clock can be set, so it can go back. To measure how long something takes, use `time.monotonic()`. It returns a `Duration` that only grows. It has a meaning only as the difference of two readings:
```cy
start := time.monotonic()
work()
print((time.monotonic() - start).format())   --> 1.204375s
```
You make a `Duration` with `time.nanos(n)`, `micros`, `millis`, `seconds`, `minutes`, `hours` and `days` (24 hours). The type itself belongs to core, so a module that does not load `time`, such as `os`, can take one. `time.Duration` names the same type.

A `Duration` adds, subtracts, negates, multiplies by an `int` and compares. A result out of the range of `Duration`, about 10000 years either way, panics with 'The duration is out of range.'.

`d.secs()` and `d.millis()` return the duration as a whole number rounded toward zero. `d.to_float()` returns it in seconds, and `d.format()` as text. Below a second, `format` takes the largest of `ms`, `µs` and `ns` that is at most the duration. From a second on, it writes hours, minutes and seconds. `format` keeps every digit. To shorten a duration for display, use `d.round(m)`, which returns the nearest multiple of `m` (halfway away from zero):
```cy
print(time.nanos(7292).format())                          --> 7.292µs
print(time.nanos(271490000).format())                     --> 271.49ms
print(time.millis(1500).format())                         --> 1.5s
print((time.hours(1) + time.millis(2500)).format())       --> 1h2.5s
print(time.nanos(133842125).round(time.millis(1)).format())   --> 134ms
```

`time.parse_duration(s)` reads that text back. It takes numbers with the units `h`, `m`, `s`, `ms`, `us` (or `µs`) and `ns`. Each number can have a fraction, and a sign can come first. `0` needs no unit. The function returns `error.Syntax` for another shape and `error.Range` past the range of `Duration`. `time.parse_duration(s, &&diag)` tells where and why.

`time.sleep(d)` pauses for `d` by the monotonic clock. The host can stop the VM while it sleeps. Inside a [fiber](#sleeping-in-a-fiber) only the fiber pauses:
```cy
d := time.parse_duration('1h30m')!
print(d == time.minutes(90))                    --> true
print(time.parse_duration('2.5s')!.millis())    --> 2500
time.sleep(time.millis(200))
```

`time.every(d)` is a generator that yields at once and then every `d`, like tokio's `interval`. Go's `time.Ticker` and Node's `setInterval` tick first after `d`. The value is the number of the tick on the schedule: 0, 1, 2 and so on. The ticks stay on the schedule from the start, so the time that the body takes does not push them later. A body that takes longer than `d` misses ticks: they are dropped, and the next tick comes at once with the number of the latest one that is due, so a jump in the numbers tells how many were missed. Stop with `break`, or take a number of ticks:
```cy
use time

for time.every(time.millis(10)).take(3) |n|:
    print('tick %{n}')   --> tick 0, tick 1, tick 2
```
Inside a fiber only the fiber waits, so each fiber of a `scope` can run its own ticker, and a ticker that is always late still gives the other fibers a turn. A `d` of 0 or less panics with 'Expected a duration over 0, found 0s.'.

A `Time` has no calendar fields. `t.utc()` and `t.to_offset(minutes)` return a `DateTime`, which has `year()`, `month()` (1 to 12), `day()`, `hour()`, `minute()`, `second()`, `nanosecond()`, `offset()`, `weekday()`, `day_of_year()` and `date()`.

These methods and functions convert a value:
* `dt.time()` returns the instant.
* `time.unix(sec)`, `time.unix(sec, nsec)`, `time.unix_millis(ms)`, `t.unix()` and `t.unix_millis()` convert between a `Time` and Unix time.
* `dt.to_offset(m)` is the same instant at another offset.
* `dt.replace_offset(m)` is the same date and time of day at another offset.

`<`, `<=`, `>` and `>=` compare two `DateTime` values by their instants, and `a - b` is the `Duration` between them, whatever the offsets and the zones. `==` compares all the fields, as for any value, so two values of the same instant at different offsets are not `==`. To compare the instants, use `time()`:
```cy
a := time.parse('2026-11-15T10:22:03+09:00')!
b := time.parse('2026-11-15T01:22:03Z')!
print(a == b)                   --> false
print(a.time() == b.time())     --> true
print(a < b or a > b)           --> false
print((a + time.seconds(5) - b).format())   --> 5s
```
A `Date` is for calendar arithmetic. The difference of two dates is a number of days. `add_months` and `add_years` keep the day of the month, or take the last day when the month is shorter. `DateTime` also has `add_days`, `add_months` and `add_years`, and they keep the time of day:
```cy
d := time.date(2024, 1, 31)!
print(d.add_months(1)!.format())        --> 2024-02-29
print(d.add_days(30)!.format())         --> 2024-03-01
print(time.date(2024, 12, 25)! - d)     --> 329
print(d.weekday())                      --> Weekday.wednesday
print(d.iso_week())                     --> IsoWeek{year: 2024, week: 5}
print(d.at(9, 30, 0)!.format())         --> 2024-01-31T09:30:00Z
```
Three calls make a value from its fields: `time.date(y, m, d)`, `time.datetime(y, mo, d, h, mi, s)` (UTC) and `time.datetime(y, mo, d, h, mi, s, nsec, offset)`. They return `error.Range` for a date that does not exist. So do the methods that move a value out of the years 1 to 9999. The operators `+` and `-` with a `Duration` panic instead, so use `add(d)` when the input is not trusted.

Three functions read a text:
* `time.parse(s)` reads RFC 3339. The text must have an offset: `Z`, `+09:00`, `+0900` or `+09`. A space can stand for the `T`, and a `,` for the `.`. For a record without an offset, use `time.parse(s, offset)`, which takes the offset to read it at.
* `time.parse_format(s, fmt)` reads other shapes by a `strptime` format. It reads a text without `%z` as UTC, or at the offset in a third argument.
* `time.parse_date(s)` reads `2026-11-15` as a `Date`.

```cy
-- Python logging, log4j
print(time.parse('2026-11-15 10:22:01,123', 540)!.format())
--> 2026-11-15T10:22:01.123+09:00

-- Common Log Format
print(time.parse_format('15/Nov/2026:10:22:01 +0900', '%d/%b/%Y:%H:%M:%S %z')!.format())
--> 2026-11-15T10:22:01+09:00

-- syslog has no year: a field that the format does not have is that of 1970-01-01T00:00:00
print(time.parse_format('Nov  5 10:22:01', '%b %e %T')!.format())
--> 1970-11-05T10:22:01Z
```
`format()` writes RFC 3339. It writes `Z` for UTC, and the fraction of the second only when it is not zero. `format(fmt)` takes a `strftime` format and returns `error.Format` for a specifier that is not in this table:

| | |
|---|---|
| Date | `%Y` (four digits), `%y` (two digits: 69 to 99 are 1969 to 1999), `%m`, `%d`, `%e` (day padded with a space), `%j` (day of the year), `%b` `%h` (`Nov`), `%B` (`November`), `%a` (`Sun`), `%A` (`Sunday`) |
| Time of day | `%H`, `%I` (12 hour clock), `%p` (`AM`, `PM`), `%M`, `%S`, `%f` (six digits), `%3f`, `%6f`, `%9f` |
| Offset | `%z` (`+0900`), `%:z` (`+09:00`) |
| Zone | `%Z`: the abbreviation of the time zone (`KST`, `EDT`). `UTC` or the offset for a value without a zone. Output only |
| Short forms | `%F` (`%Y-%m-%d`), `%T` (`%H:%M:%S`), `%R` (`%H:%M`), `%D` (`%m/%d/%y`) |
| Others | `%s` (Unix seconds), `%n`, `%t`, `%%` |
| Week | `%u` (Monday is 1, Sunday is 7), `%w` (Sunday is 0), `%G` and `%V` (ISO 8601 year and week), `%U` and `%W` (week of the year, 00 to 53, with weeks from Sunday and from Monday as in C: the days before the first Sunday or Monday are week 00) |
| Output only | `%Z` |

Names are in English. A `Date` formats with the date and week specifiers only. Parsing follows these rules:
* A number takes one or two digits. `%Y` and `%G` take four, `%y` two, `%u` and `%w` one, `%j` up to three, `%s` up to 12, and every `%f` one or more.
* `%j` cannot be used with `%m`, `%d`, `%e` or `%b`.
* A space in the format takes one or more spaces.
* A name can be short or full, in any case.
* Both offset specifiers take `Z`, `+0900`, `+09:00` and `+09`.

When you parse a text, a week gives the date together with a day of the week (`%a`, `%A`, `%u` or `%w`). Use `%U` or `%W` with `%Y` or `%y`, or `%V` with `%G`. A week cannot be used with `%m`, `%d`, `%e`, `%b` or `%j`. A day that the week does not have is `error.Range`: an example is `2026 00 Wed` by `%Y %W %a`, because the first Monday of 2026 is January 5.

When the format has a whole date (a year, and a month and a day or `%j`), a day of the week in the text must be the day of that date. `Fri 2026-11-26` by `%a %F` is `error.Range` with '2026-11-26 is a Thursday, not a Friday.'
```cy
print(time.parse_format('2026-W53-4', '%G-W%V-%u')!.format())
--> 2026-12-31T00:00:00Z
```

The parse functions return `error.Syntax` when the text has another shape, `error.Range` when a field is out of range, and `error.Format` when the format is wrong. Each but `time.parse_offset` takes a `time.Diag` as its last argument to see why:
```cy
var diag time.Diag = {}
try:
    _ = time.parse('2026-02-30T10:22:01Z', &&diag)!
else |err|:
    print('%{err}: %{diag.msg}')
--> error.Range: February 2026 has no day 30.
```
For code that works on the fields, there are `time.is_leap_year(y)`, `time.days_in_month(y, m)`, `time.parse_offset('+05:30')` (330) and `time.format_offset(330)`.

A `Zone` is a time zone with its daylight saving time. `time.zone(name)` reads one by its IANA name from the time zone database of the system. `t.to_zone(z)` or `dt.to_zone(z)` gives the date and time of day there:
```cy
ny := time.zone('America/New_York')!
t := time.parse('2026-07-04T12:00:00Z')!.time()
dt := t.to_zone(ny)
print(dt.format())               --> 2026-07-04T08:00:00-04:00
print(dt.format('%H:%M %Z')!)    --> 08:00 EDT
print(ny.offset_at(t))           --> -240
print(ny.is_dst(t))              --> true
```
`z.datetime(y, mo, d, h, mi, s)` makes a value from a clock reading in the zone. So do `d.at(h, mi, s, z)` and `dt.replace_zone(z)`, which keeps the date and time of day of `dt`.

When the clock is set forward, an hour of readings does not exist. When it is set back, an hour comes twice. Such a reading is taken the way most calendars do: a skipped time moves forward by the gap, and a repeated time is the first of the two. A last argument says otherwise: `.earlier`, `.later`, or `.reject`, which returns `error.Skipped` or `error.Ambiguous`:
```cy
print(ny.datetime(2026, 3, 8, 2, 30, 0)!.format())               --> 2026-03-08T03:30:00-04:00
print(ny.datetime(2026, 11, 1, 1, 30, 0)!.format())              --> 2026-11-01T01:30:00-04:00
print(ny.datetime(2026, 11, 1, 1, 30, 0, 0, .later)!.format())   --> 2026-11-01T01:30:00-05:00
print(ny.datetime(2026, 3, 8, 2, 30, 0, 0, .reject).unwrap_error())   --> error.Skipped

-- a record without an offset, written by a machine in New York
print(time.parse('2026-11-15 10:22:01', 0)!.replace_zone(ny)!.format())   --> 2026-11-15T10:22:01-05:00
```
A value in a zone keeps the zone. `dt.zone()` returns it, or `none` for a value without one. Arithmetic and conversion treat the zone in different ways:
* `add_days`, `add_months` and `add_years` keep the time of day and read it in the zone again, so a day can be 23 or 25 hours long.
* `+`, `-` and `add` with a `Duration` move the instant by that much.
* `utc()`, `to_offset` and `replace_offset` give a value at a fixed offset, without the zone.

```cy
noon := ny.datetime(2026, 3, 7, 12, 0, 0)!       -- the day before the clock is set forward
print(noon.add_days(1)!.format())                --> 2026-03-08T12:00:00-04:00
print((noon + time.hours(24)).format())          --> 2026-03-08T13:00:00-04:00
```
To find the wait until a clock next shows a time of day, take today's date in the zone, or the day after when that time has passed:
```cy
fn until(now time.Time, hour int, minute int, zone time.Zone) -> !time.Duration:
    local := now.to_zone(zone)
    at := local.date().at(hour, minute, 0, zone)!
    if at <= local:
        at = local.date().add_days(1)!.at(hour, minute, 0, zone)!
    return at - local

now := time.unix(1_700_000_000)!                        -- 2023-11-14T22:13:20Z
print(until(now, 7, 30, time.zone('UTC')!)!.format())    --> 9h16m40s
```
`d.secs()` rounds toward zero. To count the seconds that are left, round up with `d.subsec_nanos()`, which returns the nanoseconds below the whole seconds:
```cy
d := time.millis(1500)
left := d.secs() + (if (d.subsec_nanos() > 0) 1 else 0)
print(left)              --> 2
print(d.is_negative())   --> false
```
The database is the zoneinfo directory of the system: the one in `TZDIR`, or `/usr/share/zoneinfo` and the like. `time.zone` returns `error.NotFound` for a name that is not there. Windows and wasm have no such directory, so only `time.zone('UTC')` is found there.

You can also make a zone from data. `time.zone_from_tzif(name, bytes)` takes the bytes of a TZif file, the format of the files in that directory. `time.zone_from_posix('EST5EDT,M3.2.0,M11.1.0')` or `time.zone_from_posix('KST-9')` takes a POSIX `TZ` rule.

`time.local()` returns the zone of the system: what the `TZ` environment variable says, or else `/etc/localtime`. It returns `error.NotFound` when the system does not say (Windows, wasm), or says something that cannot be read.

`dt.format()` writes the offset and not the zone. To keep the zone in text, use `dt.format_zoned()`. It writes RFC 9557, which is RFC 3339 with the name of the zone in brackets. `time.parse_zoned(s)` reads it back:
```cy
a := ny.datetime(2026, 11, 1, 1, 30, 0, 0, .later)!
print(a.format_zoned())                                     --> 2026-11-01T01:30:00-05:00[America/New_York]
b := time.parse_zoned('2026-11-01T01:30:00-05:00[America/New_York]')!
print(b == a)                                               --> true
print(b.add_days(1)!.format_zoned())                        --> 2026-11-02T01:30:00-05:00[America/New_York]
```
The offset in the text says which of two readings it is. `parse_zoned` returns `error.Conflict` when the offset in the text is not the offset of the zone at that time, since the rules of a zone can change after a text is written. It returns `error.NotFound` when the system does not have the zone.

Other texts are read like this:
* With `Z` in the place of the offset, the instant is kept and the zone gives the offset.
* Without an offset, the text is a clock reading in the zone.
* A text without brackets is read as `time.parse` reads it.

A value without a zone is written as `format()` writes it. So is a value in a zone made from data with `zone_from_tzif` or `zone_from_posix`, because `parse_zoned` could not look its name up.

An offset of the database that is not a whole minute is rounded to the minute. These are the local mean times from before standard time, mostly before 1920.

Two zones are `==` when their name and their data are the same, and both or neither came from the database (`time.zone`, `time.local`).

The functions that fail return an [error set](#error-set-type) of the module. A comparison with a name that a function cannot return is therefore a compile error, and a `switch` over all the names needs no `else`:

| Set | Names | Returned by |
|---|---|---|
| `time.RangeError` | `Range` | `date`, `datetime`, `unix`, `unix_millis`, `add`, `add_days`, `add_months`, `add_years`, `at`, `to_offset`, `replace_offset`, `replace_zone`, `Zone.datetime` without a `Disambiguation` |
| `time.FormatError` | `Format` | `format(fmt)` |
| `time.ParseError` | `Syntax`, `Range` | `parse`, `parse_date`, `parse_duration`, `parse_offset`, and `parse_format` with `FormatError` |
| `time.ZoneError` | `NotFound`, `Syntax` | `zone`, `local`, `zone_from_tzif`, `zone_from_posix` |
| `time.DisambiguationError` | `Ambiguous`, `Skipped` | `Zone.datetime` with a `Disambiguation`, with `RangeError` |
| `time.ZonedParseError` | `Syntax`, `Range`, `NotFound`, `Conflict` | `parse_zoned` |

`RangeError` is a subset of `ParseError`, so a function declared with `time.ParseError` propagates both with `!`:
```cy
fn first_of_next_month(s str) -> time.ParseError!time.Date:
    d := time.parse_date(s)!
    return time.date(d.year(), d.month(), 1)!.add_months(1)!

try:
    print(first_of_next_month('2026-11-15')!.format())   --> 2026-12-01
    print(first_of_next_month('9999-12-15')!.format())
else |err|:
    switch err:
        case .Syntax:
            print('not a date')
        case .Range:
            print('out of range')                        --> out of range
```

### Cron schedules.
The `cron` module reads the five fields of a crontab line and finds the next time that matches, in a time zone or at an offset:
```cy
use cron
use time

s := cron.parse('30 9 * * mon-fri')!
kst := time.zone_from_posix('KST-9')!
print(s.next(kst.datetime(2027, 1, 1, 12, 0, 0)!).?)   -- 2027-01-04T09:30:00+09:00
print(s.matches(kst.datetime(2027, 1, 4, 9, 30, 0)!))    -- true
```
The fields are minute, hour, day of the month, month (`1`-`12` or `jan`-`dec`) and day of the week (`0`-`7` or `sun`-`sat`, where 0 and 7 are Sunday), as in Vixie cron. A field is a list of `*`, `n` or `a-b`, each with an optional `/step`. `@yearly`, `@monthly`, `@weekly`, `@daily` and `@hourly` stand for a whole line, and `@reboot` is an error. When both day fields are restricted, a day matches when either does: `0 0 1,15 * fri` runs on the 1st, the 15th and every Friday. `cron.parse(expr, &&diag)` tells where an expression is wrong.

`next(after)` is the first time after `after`, or `none` when there is none within 40 years (`0 0 30 2 *`). When the clocks go forward, a fixed time that is skipped (`30 2 * * *`) runs at the change, and a schedule whose minute or hour field starts with `*` skips it. When the clocks go back, a fixed time runs once, at the first of the two, and a wildcard schedule runs at both. These are the rules of Vixie cron. `matches(dt)` looks at the date and time of day only, without these rules.

`s.wait(zone)` sleeps until the next time and returns it. It looks at the clock of the system every minute: a clock that is set forward ends the wait sooner, and one that is set back makes it look for the next time again. Inside a fiber only the fiber waits:
```cy
use cron
use time

fn nightly() -> !void:
    s := cron.parse('0 3 * * *')!
    utc := time.zone('UTC')!
    while s.wait(utc) |at|:
        print('backup at %{at}')
```

### Random numbers.
The `random` module draws numbers, picks and shuffles. Its functions use a generator of the current thread. The generator is seeded from the system on first use, so each run differs:
```cy
use random

random.int(1..=6)             -- one of 1 to 6
random.int(0..len)            -- an index below `len`
random.float()                -- 0.0 up to, but not including, 1.0
random.uniform(2.0, 5.0)      -- 2.0 up to, but not including, 5.0
random.chance(0.25)           -- `true` one time in four
random.normal(170.0, 8.0)     -- normal distribution: mean, standard deviation
random.choice(names) ?else '' -- an element, `none` when `names` is empty
random.sample(names, 2)       -- 2 elements of different places
names[random.weighted({1, 5, 1})] -- the second one five times as often as each other
random.shuffle(&&names)       -- in place
```
`int` takes a range with an exclusive (`..`) or inclusive (`..=`) end, and every value of the range is equally likely. `random.next()` returns 64 random bits as an `r64`.

An empty range panics with 'The range 5..5 is empty.'. These arguments panic too:
* bounds of `uniform` that are not finite or in the wrong order
* a probability outside `0.0` to `1.0`
* a standard deviation that is negative, or a mean or standard deviation that is not finite
* a weight of `weighted` that is negative or not finite, weights with none above 0, or a sum too large for a `float`
* a count of `sample` below 0 or above the length of the list

`random.seed(n)` seeds the generator of the current thread, so that the values after it are the same in every run. Each thread has its own generator: a spawned thread is seeded from the system, and a seed of another thread does not make it repeat.

A `random.Rng(n)` is a generator of its own with the same methods, and `random.Rng()` is seeded from the system:
```cy
rng := random.Rng(42)
print(rng.int(0..100))        --> 81, in every run
print(rng.float())
rng.seed(42)                  -- starts over
```
An `Rng` cannot be copied (`r2 := rng` moves it), so two parts of a program do not draw the same values by accident. Pass it as `&&rng`.

The same seed gives the same values in every version and on every system. A release that changes the values of a seed says so in its notes. These are the methods:
* The generator is Xoshiro256++ with the seed spread by SplitMix64.
* Integers are drawn by Lemire's method without bias.
* Floats take the top 53 bits.
* `normal` uses Marsaglia's polar method.
* `shuffle` is Fisher-Yates.

The generator is not secure: its next values can be found from the values it gave. For keys, tokens and passwords, use the secure functions. They read the secure random source of the system each time:
```cy
random.secure_bytes(32)       -- []byte
random.secure_int(0..10)      -- an integer of the range, equally likely
random.token_hex(16)          -- 32 hex digits
random.uuid4()                -- '1b4e28ba-2fa1-41d2-883f-0016d3cca427'
```
They panic when the system has no secure source. `uuid4` is a UUID of version 4 (RFC 9562), like Python's `uuid.uuid4()` and JavaScript's `crypto.randomUUID()`.

Two more versions of RFC 9562 have their uses:
```cy
order_id := random.uuid7()                       -- '019b7a2c-3f10-7c4e-9a61-5d0b2e8f4c17'
host_id := random.uuid5(random.ns_dns, 'www.example.com') -- '2ed6657d-e927-568b-95e1-2665a8aea6a2'
```
A `uuid7` starts with the time in milliseconds, so the UUIDs sort by when they were made, and the index of a database key grows at its end. The UUIDs of one process increase in the order they are made, also across threads and when the clock goes back: in the same millisecond a 42-bit counter goes up, as in Python 3.14's `uuid.uuid7()`. The rest is from the secure source, but the time in it is not secret. `uuid5` is the same UUID for the same namespace and name, from their SHA-1, as Python's `uuid.uuid5`. The namespace comes first and is a UUID: `random.ns_dns`, `ns_url`, `ns_oid`, `ns_x500`, or one of your own. Another form panics: 'Expected a UUID of 36 characters, such as `random.ns_dns`, for the namespace.'

`math.random()` was moved: write `random.float()`.

### Retrying and repeating.
The `retry` module calls a function again after a wait. A `retry.Policy` says how long each wait is and when to give up. `retry.run` calls the function until it succeeds and returns its value. When the policy gives up, `retry.run` returns the last error:
```cy
use http
use retry
use time

policy := retry.exponential(time.millis(100))   -- 100 ms, 200 ms, 400 ms, ...
    .cap(time.seconds(5))                       -- no wait longer than 5 s
    .jitter(0.2)                                -- each wait 80% to 120% of that, at random
    .times(5)                                   -- at most 5 retries after the first try

res := retry.run(policy, |_| http.get(url, {timeout: time.seconds(3)}))!
```
A policy is a value. These functions make one:

| | Wait before retry `n` | Like |
| --- | --- | --- |
| `spaced(d)` | `d`, from the end of the last try. | Effect `Schedule.spaced` |
| `exponential(base)` | `base`, then twice the last wait: `base * 2^(n-1)`. | Rust `backoff`, Python `tenacity` `wait_exponential` |
| `exponential(base, factor)` | `base * factor^(n-1)`. A `factor` that is below `1.0` or not finite panics. | |
| `fixed(d)` | Until the next multiple of `d` from the first try: tries start every `d`. A try that takes longer than `d` is followed by the next one at once, the starts it missed are skipped, and the try after that is on the beat again. `d` must be more than 0. | Effect `Schedule.fixed`, Go `time.Ticker` |

These return a copy with a limit or a change, and can be chained in any order:

* `times(n)`: at most `n` retries after the first try. `times(0)` does not retry.
* `up_to(d)`: no retry that would start later than `d` after the first try. It does not stop a try that is running, so bound each try with a timeout of its own (`http.get(url, {timeout: ...})`).
* `cap(d)`: no wait longer than `d` before jitter.
* `jitter(f)`: each wait is made shorter or longer at random by up to the fraction `f` (`0.0` to `1.0`), so that clients that failed together do not retry together. For `fixed`, `f` is a fraction of the period. The random numbers come from the generator of the thread (`random.seed`).

Without `times` or `up_to` a policy does not give up. `spaced(time.nanos(0))` without them tries again at once for as long as the function fails.

`policy.delay(n)` returns the wait before retry `n` with `cap` and without jitter: `retry.exponential(time.millis(100)).delay(3)` is 400 ms. Retries count from 1, so `delay(0)` panics with 'Expected a retry of 1 or more, found 0.' A wait of `exponential` that grows past about 95 years stays there.

A negative duration panics with 'Expected a wait of 0 or more, found -1s.' The other limits panic for a value out of their range too.

The result keeps the [error set](#error-set-type) of the function. `retry.run(policy, |_| http.get(url))` is an `http.Error!http.Response`, and a function with a closed set can return it with `!`. The parameter is `op &OpaqueFunc[fn() -> %E!%T]`. `E` is the set of the function, or `error` for an open `!T`.

The function is the second argument, so you can write a lambda with a block after the call. The lambda keeps copies of the locals that it uses ([closures](#closures)), so share a counter with `^T`. The result type of the lambda comes from its `return` values. A first `return error.X`, or a `!` that leaves the lambda, makes it an open `!T`:
```cy
tries := ^0
text := retry.run(retry.spaced(time.millis(200)).times(3), |_|):
    tries.* += 1
    res := http.get(url)!
    if res.status >= 500:
        return error.ServerError                -- A status is not an error of `http.get`.
    return res.text()!
print('%{text!} after %{tries.*} tries')
```
`retry.run_if` tries again only after an error for which its last argument, `when`, returns `true`. Another error is returned at once. The error is of the set of the function, so you can write `.TimedOut` for `error.TimedOut`, and a name that the function does not return is a compile error. A named function for `when` takes that set as its parameter (`fn(err os.Error) -> bool` here), not `error`:
```cy
conn := retry.run_if(policy, |_| net.connect(host, 43, {timeout: time.seconds(2)}), |err|)!:
    return err == .TimedOut or err == .ConnectionRefused
```
`retry.repeat` calls the function, and calls it again after each wait while it succeeds. It returns the first error, or nothing when the policy stops. So `times(n)` calls the function `n + 1` times:
```cy
retry.repeat(retry.fixed(time.minutes(1)).up_to(time.hours(1)), |_|)!:
    for urls |url|:
        res := http.get(url)!
        print('%{url}: %{res.status}')
```
A value that cannot be copied (`net.Conn`) is moved out of the result. Unwrap it at the call (`retry.run(...)!:`).

`policy.start()` returns a `Backoff` for a loop of your own:
* `next()` returns the wait before the next try, or `none` when the policy gives up. It counts on the caller to wait that long before the try.
* `retries()` returns the number of waits that `next` gave.
* `elapsed()` returns the time since `start`.

```cy
b := policy.start()
while:
    res := fetch() !else |err|:
        wait := b.next() ?else return err
        print('retry %{b.retries()} in %{wait}: %{err}')
        time.sleep(wait)
        continue
    return res
```
The waits are `time.sleep`. Inside a [fiber](#sleeping-in-a-fiber) they suspend only the fiber, so the retries of several fibers run at the same time on one thread. A fiber that is cancelled while it waits ends there. Outside a fiber the waits block the thread.
```cy
scope |s|:
    s.timeout(time.seconds(30))        -- all the retries of all the URLs
    for urls |url|:
        s.start(check, {url})          -- `check` calls `retry.run(...)`: all of them wait together.
```
`up_to` bounds the retries of one `run`, and a [scope deadline](#scope-deadlines) bounds a group of them. A `repeat` that runs until it is stopped goes in a scope with `cancel_after`.

### Semantic versions.
`semver` reads versions as SemVer 2.0.0 writes them and checks them against version ranges as npm writes them. A script that needs a tool of some version asks the tool for its version and checks it:
```cy
use os
use semver

out := os.cmd({'node', '--version'}).read()!.trim()   -- v20.11.1
if !semver.satisfies(out, '>=18')!:
    panic('This script needs Node.js 18 or later, found %{out}.')
```
`semver.parse(text)` returns a `semver.Version` with `major`, `minor`, `patch`, `pre` and `build`. A `v` in front (`v1.2.3`, as git tags write it) is skipped, and all three numbers are required: `semver.parse('1.2')` is `error.Syntax`. Versions compare with `<`, `==` and the other operators, by the precedence of SemVer: a pre-release is lower than its release (`1.0.0-rc.1 < 1.0.0`), pre-release identifiers compare one by one with numbers as numbers (`beta.2 < beta.11`), and build metadata does not count (`1.0.0+a == 1.0.0+b`). `semver.order(a, b)` returns -1, 0 or 1:
```cy
use semver

var vs []semver.Version = {}
for {'1.10.0', '1.2.0', '1.2.0-rc.1'} |s|:
    vs += semver.parse(s)!
vs.sort(|a, b| a < b)
print(vs[2])                  --> 1.10.0
print(vs[0].next_minor())     --> 1.2.0
```
A range is a set of comparators, and `||` joins sets:
- `1.2.3`, `=1.2.3`, `>1.2.3`, `>=1.2.3`, `<1.2.3`, `<=1.2.3`, and several of them for all at once: `>=1.2 <2`.
- `^1.2.3` allows changes that do not change the first number that is not 0: `<2.0.0`, and `<0.3.0` for `^0.2.3`.
- `~1.2.3` allows patch releases: `<1.3.0`. `~1` is `<2.0.0`.
- `1.x`, `1.2.*`, `1` and `1.2` allow any number in the missing places, and `*` or an empty range allows every version.
- `1.2 - 2.3` is `>=1.2.0 <2.4.0`.

A version with a pre-release is in a range only when a comparator of the same set names a pre-release of the same three numbers, so `^1.2` does not pull in `1.3.0-rc.1`, but `>=1.3.0-beta` allows `1.3.0-rc.1`. `semver.parse_range(text)` reads a range once to test many versions with `r.has(v)`, and `semver.max_satisfying(tags, range)` returns the highest version in the range, skipping texts that are not versions:
```cy
use semver

tags := {'v1.2.0', 'v1.10.1', 'v2.0.0', 'latest'}
print(semver.max_satisfying(tags[..], '^1.2')!.?)   --> 1.10.1
```
An invalid range is `error.Syntax`, and `semver.satisfies(v, range)` with a `Version` returns `false` for it instead.

### Logs.
`log` writes lines with a level, a message and key-value fields, as Go's `log/slog` does. Keys are strings and values are of any type, up to six pairs after the message:
```cy
use log

log.info('served', 'path', '/users', 'ms', 12)
--> 2027-01-02T08:06:50.378Z INFO  served path=/users ms=12
log.debug('cache miss')
```
The levels are `debug`, `info`, `warn` and `error`, and lines below `info` are dropped by default. `log.at(level, msg, ...)` takes the level as a value. An odd number of arguments after the message is a compile error, as no overload takes it.

`log.setup(Options)` sets the least level, the format, whether lines start with the time, and where they go: stderr, stdout or the end of a `file`. The `.json` format writes one object a line (JSON Lines). The module reads no environment variable, so a script reads `LOG_LEVEL` itself:
```cy
use log
use os

level := log.parse_level(os.get_env('LOG_LEVEL') ?else 'info') ?else log.Level.info
log.setup({level: level, format: .json, time: false})!
log.warn('disk', 'free', 0.08)
--> {"level":"warn","msg":"disk","free":0.08}
```
`log.with(key, value, ...)` returns a `Logger` whose lines all have these fields, with the same methods:
```cy
use log

req := log.with('request_id', '7f3a')
req.info('done', 'status', 200)
--> 2027-01-02T08:06:50.379Z INFO  done request_id=7f3a status=200
```
A value is turned into text only for a line that is written, but the arguments are computed before the level is checked; put a costly one behind `if log.enabled(.debug):`. In the text format, a value with a space, `=`, `"` or a backslash is quoted, and control characters, U+2028, U+2029, backslashes and bytes that are not UTF-8 are written as escapes (`\n`, `\x1b`, `\u2028`, `\\`, `\xff`) in the message, the keys and the values, so logged input cannot make a line of its own or send codes to the terminal. The message is not quoted: programs read the `.json` format, where bytes that are not UTF-8 become U+FFFD. `setup` sets every setting, so the ones that it leaves out go back to their defaults; `log.set_level` changes only the level. The settings belong to the process, and each line is written whole, so lines of threads and fibers do not mix. `use log` hides the builtin `log(x)`, which sends a value to the host of an embedded VM, in that file.

## Importing.
The `use` statement can import modules. Builtin and std modules such as `math` can be imported without any configuration:
```cy
use math

print(math.cos(0))
```
When a `use` statement contains only a single identifier, it reuses the module name as the local name.

To bind to a different local name, write the name before the import specifier. The import specifier must then be a string literal:
```cy
use m 'math'

print(m.sqrt(2.0))
```

### Import file.
Source files can be imported from the local file system:
```cy
-- Importing a module from the local directory.
use b 'bar.cy'

print(b.myFunc())
print(b.myVar)
```

### Import URL.
Source files can be imported from the Internet:
```cy
-- Importing a module from a CDN.
use rl 'https://mycdn.com/raylib.cy'
```

When the URL is a GitHub repository (`https://github.com/<owner>/<repo>`), the CLI imports `mod.cy` from the root of its `master` branch.

The URL must start with `https://`. Anyone on the network path can change what `http://` returns, so it is only allowed for this computer: `localhost` and `127.0.0.0/8`. Any other host is a compile error: 'Cannot import `http://...` over `http`, which does not protect the source from changes. Use `https`.' A redirect that leaves `https`, or that goes from this computer to `http://` on another host, is also an error.

The CLI downloads a URL once and keeps the content in `~/.cyber/url`. Later runs use that copy, even if the server has a newer one. `cyber -r main.cy` downloads every URL of the script again. The libraries of `#c.bind_lib('https://...')` and the files of `os.cache_url` are in the same cache. Two URLs share a copy only if they are the same text.

The cache records the SHA-256 of the content and compares it on every use. When they differ, the import stops with 'The cached copy of `https://...` is damaged. Run the script with `cyber -r` to download it again.' This finds a damaged file. It does not prove who wrote the module: whoever can write to `~/.cyber` can change both the content and the hash, and the first download trusts the server. A download that is cut is an error if the server sent the length of the content. If the server only closes the connection at the end, the CLI cannot tell.

### Import a symbol.
A symbol of an imported module is bound to a local name with an alias. `use os.read_file` is a compile error, since `use` takes a module name:
```cy
use os
use read_file = os.read_file

print(read_file('bar.cy')!)
```

### Import all.
If the alias name is the wildcard character, all symbols from the module are imported into the using namespace. *This feature is experimental and may be removed in a future version.*
```cy
use * 'math'

print(sqrt(2.0))
```

### Circular imports.
Circular imports are allowed. In the following example, `main.cy` and `foo.cy` import each other without problems.
```cy
-- main.cy
use foo 'foo.cy'

fn print_b():
    foo.print_c()

foo.print_a()

-- foo.cy
use main 'main.cy'

fn print_a():
    main.print_b()

fn print_c():
    print('done')
```
This does not imply that circular symbol dependencies are allowed. Different symbols have their own rules for circular dependencies.

### Destructure import.
Names of a module can be imported directly, without a name for the module. The module is written as a string literal:
```cy
use { cos, pi } from 'math'

print(cos(pi))     --> -1.0
```
A list can span lines and end with a comma. A name brings everything that the module declares under it: every overload of a function, a type, a template, a constant or a global. A global stays the global of the module, so an assignment changes it there.

The module name is not bound. Write `use math` as well to use `math.sin`.

Only a name that the module declares can be imported. A name that the module has from a `use` of its own is the compile error 'Cannot import `x` from `m`. The module only has it from a `use`. Import it from the module that declares it.'. A missing name, a private name and a name that is already declared are compile errors too.

Modules can import names from each other. `from` is a keyword only here. A name cannot be changed in the list: bind a type or a function without overloads to another name with a [symbol alias](#symbol-alias).

## Exporting.
All symbols are exported by default without any additional modifiers:
```cy
fn foo():          
    pass

global state int = 234

type Foo:
    a float
```

Any symbol alias declared from `use` is not exported:
```cy
-- Not visible from other modules.
use math
```

## Symbol visibility.
Symbols can have private visibility when declared with a `-` prefix.
This only allows the source module to access the symbol:
```cy
-type Foo:
    a int
    b int

-fn add(a, b int) -> int:
    return a + b
```
The prefix applies to functions and methods, globals, constants, types (including templates, traits and type aliases) and [fields](#field-visibility).

The module is the file that declares the symbol, so `m.add(1, 2)` from another module is a compile error: `Cannot access the private symbol `add` in `m`. A symbol declared with `-` is only visible to the module that declares it.` A `use *` import skips private symbols.

Overloads of one function share one visibility: declaring `fn f(a int)` and `-fn f(a float)` is a compile error.

A `persist_main` session (the REPL) counts as one module, whatever uri each eval is given. A private symbol declared by an earlier eval therefore stays visible to the next one and to `cl_vm_validate`.

## Symbol alias.
`use` can create an alias to another symbol:
```cy
use eng 'lib/engine.cy'

use Vec2 = eng.Vector2
```

## Structuring a script.
A short script can read, decide and print in one place. When a script has rules worth testing, keep them apart from the parts that touch the outside. The directories in [`examples/`](https://github.com/soomtong/cyber/tree/master/examples#domain-versions-by-category) hold whole scripts written this way, each beside a plain version. Their files have this order:

| Part | Holds | Prints, reads or waits |
| --- | --- | --- |
| Domain | The types and the rules | No |
| Reading | Text to domain values | No |
| Words | Domain values and failures to text | No |
| Disk, Network | The functions that touch the outside | Yes |
| Program | `main`, which joins the parts | Yes |

The compiler does not check this order. A signature shows most of it: a function that takes every input as a parameter and returns every result can be tested without files or a clock.

### Types that hold the rules.
Give a value that must not be mixed up with another a [newtype](#newtypes), and a value that is one of several things a [choice](#choices). A case holds only what makes sense for it, so there is no combination of fields to check later:
```cy
type Bounds:
    min ?float
    max ?float

-- A length limit on a number, or bounds on a date, cannot be written.
type Kind enum:
    case text ?int
    case number Bounds
    case date

fn (&Kind) accepts(cell str) -> bool:
    switch self.*:
        case .text |limit|:
            return limit == none or cell.count() <= limit.?
        case .number |b|:
            x := float.parse(cell) !else return false
            return (b.min == none or x >= b.min.?) and (b.max == none or x <= b.max.?)
        case .date:
            return cell.len() == 10

age := Kind.number({min: 0, max: 150})
print(age.accepts('36'))     --> true
print(age.accepts('-4'))     --> false
```

A value that needs a check gets one function that makes it, `parse` or `of`, and [private fields](#field-visibility). The rest of the script takes the type and does not check again. The fields are private to the file, so inside the file that declares the type the `-` is a note to the reader.

### Failures as values.
A function that exits the script on a mistake cannot be tested or used again. Return the failure, and let `main` decide what to print and which status to exit with.

When the name of the failure says enough, use an [error set](#error-set-type). An error holds no values. When the message needs some, such as the line and the cell, return a choice of the result and the mistake:
```cy
type Entry(name str, amount int)

type Mistake enum:
    case no_amount int
    case bad_amount BadAmount

type BadAmount(line int, text str)

type Ledger enum:
    case entries []Entry
    case mistake Mistake

fn read_ledger(text str) -> Ledger:
    res := []Entry{}
    for text.lines() |i, line|:
        words := line.split()
        if words.len() != 2:
            return .mistake(.no_amount(i + 1))
        amount := int.parse(words[1]) !else return .mistake(.bad_amount({i + 1, words[1]}))
        res += Entry{words[0], amount}
    return .entries(res)

fn (&Mistake) text() -> str:
    return switch self.*:
        case .no_amount |line| => 'line %{line}: expected a name and an amount'
        case .bad_amount |m| => 'line %{m.line}: `%{m.text}` is not an amount'

switch read_ledger('tea 3\nmug x'):
    case .entries |entries|: print(entries.len())
    case .mistake |m|: print(m.text())     --> line 2: `x` is not an amount
```
The sentence is made in one place, so a test can compare the mistake itself, and another output such as JSON does not take a sentence apart. `!` does not pass such a mistake on. The caller handles it with `switch`.

A payload that cannot be copied, such as a `Map`, is captured by borrow: `case .index |&m|:`.

### Decide, then act.
Split a change to the outside in two. One function decides what to do and returns it as a value, and another does it. Printing the plan is then a dry run, and a test compares the plan:
```cy
type Step enum:
    case copy str
    case remove str

-- What makes the directory with `there` hold the names `wanted`.
fn plan(wanted []str, there []str) -> []Step:
    steps := []Step{}
    for wanted |name|:
        if !there.contains(name):
            steps += Step.copy(name)
    for there |name|:
        if !wanted.contains(name):
            steps += Step.remove(name)
    return steps

steps := plan({'a', 'b'}, {'b', 'c'})
print(steps == []Step{.copy('a'), .remove('c')})     --> true
```

Pass in the current time, a random generator or the text of a file as a parameter. A rule that must ask while it runs, such as whether a name is taken, takes a function:
```cy
use time

fn is_fresh(written time.Time, now time.Time) -> bool:
    return now - written < time.hours(24)

fn free_name(name str, taken Func[fn(str) -> bool]) -> str:
    res, n := name, 1
    while taken(res):
        n += 1
        res = '%{name}-%{n}'
    return res

noon := time.unix(1767355200, 0)!
print(is_fresh(noon, noon + time.hours(30)))                      --> false
print(free_name('log', |s| s == 'log' or s == 'log-2'))           --> log-3
```
`main` passes `time.now()` and `|s| os.file_exists(s)`.

### When to leave it out.
Do not wrap a value that nothing can be mixed up with, or add a type that checks nothing. A script that shows one algorithm, or runs three commands in order, is clearer as plain functions.

# FFI.

<table><tr>
<td valign="top">

* [C primitives.](#c-primitives)
* [Pointers.](#pointers-1)
  * [Address of.](#address-of)
  * [Dereferencing pointers.](#dereferencing-pointers)
  * [Pointer indexing.](#pointer-indexing)
  * [Pointer arithmetic.](#pointer-arithmetic)
* [Pointer spans.](#pointer-spans)
* [C strings.](#c-strings)
* [C structs.](#c-structs)
* [C unions.](#c-unions)
* [Zero values.](#zero-values)
</td><td valign="top">

* [Binding to C.](#binding-to-c)
  * [Runtime binding.](#runtime-binding)
  * [`extern` functions.](#extern-functions)
  * [`extern` variables.](#extern-globals)
  * [cbindgen.cy](#cbindgency)
</td>
</tr></table>

[^top](#table-of-contents)

## C primitives.
[mod c](api.html#c) contains aliases to C types that depend on the compiler or the architecture. Use them when you generate bindings or interface with C.

This table maps Cyber to C primitive types:

| Cyber | C |
| --- | --- |
| `void` | `void` |
| `i8` | `int8_t` |
| `r8`, `byte` | `uint8_t` |
| `c_char` | `char` |
| `i16` | `int16_t` | 
| `r16` | `uint16_t` | 
| `c_short` | `short` |
| `c_ushort` | `unsigned short` | 
| `i32` | `int32_t` | 
| `r32` | `uint32_t` | 
| `c_int` | `int` |
| `c_uint` | `unsigned int` |
| `i64`, `int` | `int64_t` | 
| `r64` | `uint64_t` | 
| `c_long` | `long` |
| `c_ulong` | `unsigned long` | 
| `c_longlong` | `long long` | 
| `c_ulonglong` | `unsigned long long` | 
| `f32` | `float` |
| `f64`, `float` | `double` |
| `N/A` | `long double` | 
| `Ptr[T]` | `T*` |

## Pointers.
A `Ptr[T]` type is an unmanaged reference type to the address of a `T` value.
`none` evaluates to NULL or 0:
```cy
var ptr Ptr[int] = none
```

An address can be cast to a pointer type:
```cy
var ptr Ptr[int] = as 0xDEADBEEF
```

### Address of.
The `*` operator returns the address of a value as a pointer `Ptr[T]`:
```cy
value := 123
ptr := *value
ptr.* = 1000

print(value)
--> 1000
```

The right side of a `*` has higher precedence, so it can refer to an inner member:
```cy
type Vec2 cstruct:
    x float
    y float

v := Vec2{}
ptr := *v.x
```

### Dereferencing pointers.
Pointers are dereferenced with the `.*` operator:
```cy
a := 123
ptr := *a
print(ptr.*)
--> 123

ptr.* = 10
print(a)
--> 10
```

Accessing a member automatically dereferences the parent pointer:
```cy
type Vec2 cstruct:
    x float
    y float

v := Vec2{x: 30, y: 40}
ptr := *v
print(ptr.x)   --> 30.0
```

### Pointer indexing.
The index operator can access the nth element:
```cy
arr := alloc(int, 10).ptr
arr[5] = 123
print(arr[5])
--> 123
```
A negative index locates the element before the pointer's address.

Slicing returns a new span `PtrSpan[T]` over the given range:
```cy
span := arr[0..5]
```

### Pointer arithmetic.
Addition advances the address of `Ptr[T]` by the size of `T`:
```cy
arr := alloc(int, 10).ptr
arr += 1
(arr + 3).* = 234
print((arr + 3).*)    --> 234
```

Subtraction between two pointers of the same type returns the difference in units of `T`:
```cy
fn pc_off(base Ptr[Inst], pc Ptr[Inst]) -> int:
    return pc - base
```

## Pointer spans.
A pointer span contains a pointer and a length. Its type is written `PtrSpan[T]`, where `T` is the element type.

Read and write to the nth element with the index operator: 
```cy
span := alloc(int, 10)
span[0] = 1
print(span[0])
--> 1

span[1] = 123
print(span[1])
--> 123
```

A `PtrSpan` has bounds checking when runtime safety is enabled:
```cy
print(span[100])
--> panic: The index 100 is out of bounds.
```

A `PtrSpan` can be sliced:
```cy
a := span[0..2]
```

## C strings.
There are utilities in the `c` module to convert between `str` and a zero terminated C string:
```cy
use c

s := c.from_strz('c string')
c_str := c.to_strz(s)
```

A `str` can also be constructed with zero appended as the last character. Since `str` is a managed type, it does not need an explicit free:
```cy
sz := str.initz('c string')
```

## C structs.
A `cstruct` type mimics the memory layout of a C struct type:
```cy
type Data cstruct:
    x   float
    y   float
    ptr Ptr[int]
```

A `cstruct` may contain:
* C struct and union types.
* Primitive types.
* `enum` types.

## C unions.
A `cunion` type mimics the memory layout of a C union type:
```cy
type Data cunion:
    case i int
    case f float
    case s Foo
```

A `cunion` may contain:
* C struct and union types.
* Primitive types.
* `enum` types.

A borrow type (`&T`) cannot be a case payload, because a union does not track what its case borrows. Use `Ptr[T]` instead.

A `cunion` type is constructed with a case wrapping its payload. The bytes past a smaller case are zeroed:
```cy
cdata := Data.i(123)

print(cdata.i)
--> 123
```

Assigning a case stores its payload at the start of the union, like C, and leaves the rest of the bytes as they were. You can read and assign a case through a reference too:
```cy
cdata.i = 7
dr := &cdata
dr.f = 2.5
print(cdata.f)
--> 2.5
```

A case that holds a pointer into the stack (`Data.p(&x)` for a `Ptr[int]` case) still points to its value when a deep call moves the stack. A union has no tag, so for this move the VM treats the bytes in which any case can hold a pointer as a pointer. An integer case whose value happens to be an address in the moved stack therefore changes with it, as a pointer read as an integer would in C.

A case of a union that is not in a place, such as the result of a call, is read like a field of a struct result: `make().v[1]` indexes the case. It cannot be assigned: `make().i = 7` is the compile error 'Cannot assign to a field of a temporary value. Assign the value to a variable first.'

A union has no `==`, because it is not known which case it holds. `a == b` is the compile error '`Data` has no `==` operator.' Compare the case that you mean, as in `a.i == b.i`.

## Zero values.
Uninitialized C struct members default to their zero values:
```cy
type Vec2 cstruct:
    x float
    y float

v := Vec2{}
print(v.x)      --> 0.0
print(v.y)      --> 0.0
```

The following shows the zero values of C and C compatible types:

|Type|Zero value|
|---|---|
|`bool`|`false`|
|`i8`|`0`|
|`i16`|`0`|
|`i32`|`0`|
|`i64`, `int`|`0`|
|`r8`, `byte`|`0`|
|`r16`|`0`|
|`r32`|`0`|
|`r64`|`0`|
|`f32`|`0.0`|
|`f64`, `float`|`0.0`|
|`Ptr[T]`|`none`|
|`type T cstruct`|`{}`|
|`type T cunion`|`{}`|

## Binding to C.
Cyber supports binding to an existing C ABI compatible library at runtime.
This allows calling into dynamic libraries created in C or other languages.
Static linking is not available: the bytecode VM is the only backend.

There are two approaches to binding a C library:
1. Runtime binding. The C library is loaded and bound upon program start-up.
2. When embedding [`libcyber`](#libcyber), compiler hooks can bind VM or C functions with the host language.

### Runtime binding.
An example can be found in [ffi.cy](https://github.com/soomtong/cyber/blob/master/examples/ffi.cy).

`#extern` bindings are resolved from a dynamic library upon program startup. An extern function is called through glue that is built into Cyber when its signature meets these conditions:
* The parameters are integers, `bool`, pointers or `float`.
* There are at most 8 parameters, or at most 3 when one of them or the result is a `float`.
* The function returns one of these types or nothing.

Any other signature is compiled at startup with `libtcc`. Examples are a struct by value, `f32`, a variadic function, and a function with a body that C calls.

The extern functions of the standard modules (`os`, `math`, ...) are bound at startup only when the program can reach a call of them, so a program does not pay for the ones that it never uses. The extern functions of a script are all bound at startup, and a symbol that the library does not have fails the program before it runs.

`c.bind_lib` tells the compiler where to look for the dynamic library. The extern declarations in the same module are then resolved at runtime:
```cy
#c.bind_lib('./mylib.dylib')
```
A path with a directory component is opened as is. A bare file name is searched by the system loader: `LD_LIBRARY_PATH`, the directory of the `cyber` executable, then the system library paths. To load a library from the current directory, use an explicit path like `./mylib.so`.

### `extern` functions.
An `extern` function is configured with a C call convention and registered for runtime binding:
```cy
#[extern]
fn SDL_CreateWindow(title Ptr[c_char], w c_int, h c_int, flags WindowFlags) -> Ptr[Window]
```

You can declare the extern symbol name if it differs from the API name:
```cy
#[extern='SDL_CreateWindow']
fn CreateWindow(title Ptr[c_char], w c_int, h c_int, flags WindowFlags) -> Ptr[Window]
```

The example above would be bound to this C function:
```c
SDL_Window* SDL_CreateWindow(const char *title, int w, int h, SDL_WindowFlags flags);
```

An `extern` function is bound by the `c` module, so the `c` module must be loaded: `use c`, or a module that imports it. Otherwise the declaration is a compile error: 'An `#[extern]` function needs the `c` module. Add `use c`.'

An `extern` function with a body is a Cyber function that C can call. Its C entry is made at startup, and passing the function to a C function as a callback hands over that entry. A call from Cyber runs the body directly in the VM:
```cy
use c

type Callback = #[extern] fn(a int, b int) -> int

-- A C function of the library: `int apply(int a, int b, int (*cb)(int, int))`.
#[extern]
fn apply(a int, b int, cb Callback) -> int

#[extern]
fn add(a int, b int) -> int:
    return a + b

print(add(1, 2))         -- A direct call in the VM.
print(apply(1, 2, add))  -- C calls `add` through its C entry.
```

C can call the entry only while the VM runs the thread that handed it over, which means during a call into C from that thread. A library that keeps the pointer and calls it after the eval returned, or from a thread of its own, panics with 'expected existing thread.'.

An extern function with a body cannot be the entry of `spawn` or `fiber`, because they call their entry through its C entry. The error is 'An extern function with a body cannot be the entry of `spawn`. Call it from a function instead: `spawn run(...)` with `fn run(...)` that calls `add`.' A C function without a body can be the entry.

A function value of an extern function (`fp := add`) is its C entry too. Calling the value (`fp(1, 2)`), or passing it as the entry of `spawn`, `fiber` or `Scope.start`, runs the body as C calls it.

A body that C calls runs under the C frames of the call, which the VM cannot unwind or suspend:
- A panic in the body prints its report, with the C function as a `<host>` frame of the trace, and ends the process with exit code 1. It is not caught by the eval, so an embedding host does not get it back as an error.
- A `suspend` in the body panics with 'Cannot suspend across a host call.'.
- When the eval is stopped in the body, the body returns zeroes to C, which runs on with them. The cause of the stop can be `cl_vm_interrupt`, the fuel limit, or a panic of the main thread that stops spawned threads. The eval stops when the C function returns, before the result is used. If the C function was called through a function value, the eval stops at the next checkpoint.
- The VM stack can grow in the body (deep recursion) like anywhere else. The stack then moves, so a pointer to a local of the VM (`*xs[1]`) that C keeps across the callback points to freed memory. Pass C memory, or a value, instead.

### `extern` globals.
An `extern` global is registered for runtime binding. It is declared with the type of the C variable, and the script reads and writes the variable of the library:
```cy
use c

#[extern] global count i32
#[extern] fn bump() -> i32

print(count)       --> 5
count = 40
print(bump())      --> 41
```

The example above would be bound to this C code:
```c
int count = 5;
int bump(void) { return ++count; }
```
You can declare the extern symbol name as for a function: `#[extern='lib_count'] global count i32`.

An `extern` global cannot be read in the initializer of another global, because it is bound after the global initializers run.

An `extern` global is bound once, to one address. A thread-local C variable such as `errno` does not fit that, because every thread would read the variable of the thread that bound it. Call the function that gives the variable of the calling thread instead (`lc.errno()` reads `__errno_location()` on Linux and `__error()` on macOS).

## cbindgen.cy
[cbindgen.cy](https://github.com/soomtong/cyber/blob/master/src/tools/cbindgen.cy) is a script that automatically generates bindings from a C header file. Some example bindings that were generated include: [LLVM](https://github.com/soomtong/cyber/blob/master/src/tools/llvm.cy) and [MD4C](https://github.com/soomtong/cyber/blob/master/src/tools/md4c.cy). There is also [Raylib](https://github.com/fubark/ray-cyber), written for the original Cyber.

# libcyber.

<table><tr>
<td valign="top">

* [Create VM.](#create-vm)
* [Override `print`.](#override-print)
* [Eval script.](#eval-script)
  * [Eval return.](#eval-return)
  * [Compile errors.](#compile-errors)
  * [Asking what a name is.](#asking-what-a-name-is)
  * [Checking a script without running it.](#checking-a-script-without-running-it)
  * [Limiting an eval.](#limiting-an-eval)
* [Module loader.](#module-loader)
  * [Checking bodies on use.](#checking-bodies-on-use)
  * [Allowing modules.](#allowing-modules)
  * [Denying raw pointers.](#denying-raw-pointers)
  * [Denying threads.](#denying-threads)
  * [Denying C FFI.](#denying-c-ffi)
  * [Session reset.](#session-reset)
  * [Allocation failure.](#allocation-failure)
</td><td valign="top">

* [Function binding.](#function-binding)
  * [VM functions.](#vm-functions)
  * [Suspending an eval.](#suspending-an-eval)
* [Global binding.](#global-binding)
* [Type binding.](#type-binding)
</td>
</tr></table>

[^top](#table-of-contents)

With `libcyber` you can embed the Cyber compiler and VM into an application. Cyber's builtin types, functions, and the CLI app were built using `libcyber`.

The API is defined in the [C header file](https://github.com/soomtong/cyber/blob/master/src/include/cyber.h).
The examples shown below can be found in the repository under [libcyber](https://github.com/soomtong/cyber/blob/master/examples/libcyber). They are in C, but they can easily be translated to C++ or any C-ABI compatible language.

Types and constants of the C API begin with `CL`, and functions begin with `cl`.

## Create VM.
A VM instance is required to compile and interpret Cyber code. To create a new VM instance, call `cl_vm_init`. It returns NULL when there is no memory for the VM:
```c
#include "cyber.h"

int main() {
    CLVM* vm = cl_vm_init();
    if (vm == NULL) return 1;
    // ...
    cl_vm_deinit(vm);
    return 0;
}
```

## Override `print`.
The builtin `print` function does nothing by default. To make it print to stdout, for example, override it:
```c
void printer(CLThread* t, CLBytes str) {
    printf("Invoked printer: %.*s\n", (int)str.len, str.ptr);
}

int main() {
    // ...
    cl_vm_set_printer(vm, printer);
    // ...
}
```
`prints` invokes the printer once. `print` invokes it twice, once for the value's string and once for the new line character.

`eprint` and `log` can be overridden in the same way:
```c
void eprinter(CLThread* t, CLBytes str) {
    fprintf(stderr, "Invoked eprinter: %.*s\n", (int)str.len, str.ptr);
}

void logger(CLVM* vm, CLBytes str) {
    fprintf(stderr, "Invoked log: %.*s\n", (int)str.len, str.ptr);
}

int main() {
    // ...
    cl_vm_set_eprinter(vm, eprinter);
    cl_vm_set_logger(vm, logger);
    // ...
}
```

## Eval script.
`cl_vm_eval` compiles and evaluates a script.
```c
CLBytes src = CL_BYTES(
    "a := 1\n"
    "print(a + 2)\n"
);

CLEvalResult res;
CLResultCode code = cl_vm_eval(vm, src, &res);
if (code == CL_SUCCESS) {
    printf("Success!\n");
} else {
    CLBytes summary = cl_vm_error_summary(vm);
    printf("%.*s\n", (int)summary.len, summary.ptr);
    cl_vm_freeb(vm, summary);
}
```
`cl_vm_eval` returns a result code that indicates whether it was successful.

### Eval return.
To return a value to the host, the script needs a main function with a return type:
```c
CLBytes src = CL_BYTES(
    "fn main() -> int:\n"
    "  a := 1\n"
    "  return a + 2\n"
);

CLEvalResult res;
CLResultCode code = cl_vm_eval(vm, src, &res);
if (code == CL_SUCCESS) {
    printf("returned %lld\n", *(int64_t*)res.res);
}
```

### Compile errors.
When the result code is `CL_ERROR_COMPILE`, `cl_vm_compile_error_summary` returns the message, the source line and a marker under the reported range. By default the compiler stops at its first error, so there is one error per compile. The text has no terminal escape codes. A host that prints to a terminal can color the marker with `cl_vm_set_error_color(vm, true)`.

`cl_vm_compile_error` returns the same error as data, so that a host does not parse the summary:
```c
CLCompileError err;
if (cl_vm_compile_error(vm, &err)) {
    // `line` and `col` start at 0. `col` and `len` count bytes.
    if (err.has_loc) {
        printf("%.*s:%u:%u: ", (int)err.uri.len, err.uri.ptr, err.line + 1, err.col + 1);
    }
    printf("%.*s\n", (int)err.msg.len, err.msg.ptr);
}
```
`msg` and `uri` are owned by the VM and stay valid until its next eval, compile, validate or reset. `kind` is `CL_REPORT_TOKEN_ERROR`, `CL_REPORT_PARSE_ERROR` or `CL_REPORT_COMPILE_ERROR`. `cl_vm_compile_error` returns false if the last result was not `CL_ERROR_COMPILE`.

For a host that marks errors in an editor, `cl_vm_compile_report` returns the whole reported range. `cl_vm_compile_report_note` returns the other places that the summary prints with an error:
```c
size_t count = cl_vm_compile_report_count(vm);
for (size_t i = 0; i < count; i += 1) {
    CLReport rep;
    cl_vm_compile_report(vm, i, &rep);
    // Lines and columns start at 0, columns count bytes, and the end is exclusive.
    // `pos` and `end_pos` are the same range as byte offsets in the source.
    if (rep.has_loc) {
        printf("%u:%u-%u:%u: ", rep.line + 1, rep.col + 1, rep.end_line + 1, rep.end_col + 1);
    }
    printf("%.*s\n", (int)rep.msg.len, rep.msg.ptr);

    CLReport note;
    for (size_t j = 0; cl_vm_compile_report_note(vm, i, j, &note); j += 1) {
        // `First declared at:` with the first declaration, or the call that expanded a template (empty `msg`).
    }
}
```
A range can end on a later line than it starts. A token or parse error reports a position. Its range is the code point there, or empty at the end of a line.

When the compiler knows the edit that fixes an error, `has_fix` is set. To apply the edit, replace the bytes `fix_pos` to `fix_end_pos` (exclusive) of the source with `fix_text`. Errors that have a fix include:

* a misspelled member (`Did you mean ...?`)
* a misspelled name from an error set
* a function that was renamed in its module
* `xs = xs.append(v)`
* a `switch` that misses cases of an enum, a choice or an error set. The edit adds the `case`s after its last case.

`fix_title` says what an edit does when it is not one name written over another (`Add the missing cases`), and is empty otherwise. `cyber-lsp` offers the edit as a quick fix. A note never has a fix.

By default the compiler stops at its first error and the count is 0 or 1. `cl_vm_set_error_recovery(vm, true)` lets it go on and report more errors:

* Syntax errors: every syntax error is reported, up to 100 in a source. An error in a token, such as a string without its closing quote, is reported alone, because the source is not parsed then. A statement with a syntax error is skipped together with the lines indented under it, and parsing goes on at the next line of the same block or of a block around it. A source with a syntax error is not checked further, so its other errors are reported once the syntax errors are fixed.
* Errors in declarations: every declaration is resolved. When a signature, the fields of a type, the type of a global or of a const, or a type alias fails, it is reported and the next declaration is resolved. A declaration that refers to one that failed fails without a report of its own. When a type, a type alias, a global or a hook (a function whose name starts with `@`) failed, no body is checked, so the errors in bodies are reported once those declarations are fixed. A function, a method or a const that failed is left out instead and the bodies are checked: a statement that names it is skipped without a report of its own, also when another declaration or a local has the same name.
* Errors in bodies: the main block, each function and each method is checked again without the statement that failed. The errors of its other statements are therefore reported too, and the other bodies are still checked. A statement that failed to declare a local (`x := ...`) ends its block, so the uses of the local after it are not reported as undeclared. A body is checked at most ten times.

A `use` that names a symbol that does not exist (`use q = os.nope`, an item of `use { a, b } from 'mod'`) is reported like a declaration, and the bodies are still checked: a statement that names the alias fails without a report of its own.

An error in a top level compile-time statement, a `use` of a module that cannot be loaded or a template header still ends the compile.

With or without recovery, the result of a compile with errors is `CL_ERROR_COMPILE` and nothing is run. The summary and `cl_vm_compile_error` describe the first error.

A compile error does not end a session. The next eval or validate compiles on top of what the evals before the failed one left. With `persist_main`, their locals and declarations are still there. Nothing that the failed script declared is kept, including a method that it declared for a type of an earlier eval. When the first compile of a VM fails, the next eval resets the VM. A `fn main()` is the program of the eval that declares it. A later eval runs its own statements, and can call that `main` like any other function.

A module that the failed compile loaded for the first time is loaded again by the next `use`. The module loader is called again for such a module. Make it return the same source for the same module.

The template instances that the failed compile expanded from earlier modules (`[]str` with `sort`) are checked and generated by the next compile. If the body of such an instance does not compile (`Map[[]int, int]` behind an earlier error), the next compile drops the instance instead of reporting its error. A later use of the instance reports that it could not be expanded.

These instances are checked before the next compile resolves the script. The script itself is therefore compiled once, and the module loader, the resolvers and the compile-time host functions are not called again for it.

### Asking what a name is.
For editor tooling, `cl_vm_set_symbol_info(vm, true)` makes the compiler record what the names in the main source refer to. After a compile, `cl_vm_symbol_at` describes what is at a byte offset:
```c
cl_vm_set_symbol_info(vm, true);
cl_vm_validate(vm, src);

CLSymbolInfo info;
if (cl_vm_symbol_at(vm, pos, &info)) {
    // `fn add(a int, b int) -> int`, `total int`, or the type of an expression.
    printf("%.*s\n", (int)info.detail.len, info.detail.ptr);
    if (info.has_def) {
        // The declaration is at bytes `def_pos`..`def_end_pos` of the source `def_uri`.
    }
}
```
The content of `detail` depends on what is at the offset:

* For a function, a type, a constant or a global, it is the first line of the declaration.
* For a local, a parameter or a field, it is `name Type`.
* For any other expression, it is the type.

`info.kind` tells a local (`CL_SYMBOL_LOCAL`) from something declared outside of a function body (`CL_SYMBOL_DECL`) and from an expression that is not a name (`CL_SYMBOL_EXPR`).

The compile may have failed: what was resolved before the error is still answered. `detail` and `def_uri` are owned by the VM and stay valid until the next `cl_vm_symbol_at` call, eval, compile, validate or reset.

`cl_vm_symbol_refs(vm, pos, &ranges)` finds the places in the main source that name the same thing as the name at `pos`. It returns their number and sets `ranges` to them. The places are the uses and, if the thing is declared in the main source, the name in the declaration. Uses in other modules are not found.

You can ask about a name in a declaration of the main source in the same way as about a use of it.

To find the uses of a symbol in the other sources of a project, compile each of them as the main source. Then call `cl_vm_symbol_refs_to(vm, def_uri, def_pos, &ranges)` with the declaration that `cl_vm_symbol_at` reported.

`cl_vm_type_def_at(vm, pos, &info)` answers with the declaration of the type of what is at `pos`: of a local, a parameter, a field or any other expression, or of the type that is named there. It fills the same `CLSymbolInfo`: `def_uri`, `def_pos` and `def_end_pos` are the declaration of the type and `detail` is its name. A borrow, a pointer, an option and a result lead to the type they hold, so `&Vec2`, `?Vec2` and `!Vec2` all answer with `Vec2`. It returns false when nothing was recorded at `pos` or the type has no declaration in a source.

`cl_vm_implementations_at(vm, pos, &locs)` finds what implements the trait or the trait method that is named at `pos`. For a trait these are the declarations of the types that declare it with `with`. For a method of a trait, or a call of one through the trait, these are the methods of those types that implement it. It returns their number and sets `locs` to an array of `CLLocation`, each a source (`uri`) and a range in it (`pos`, `end_pos`). Only the types of the last compile are known: those of the main source and of the modules it uses.

For completion, two functions list items. Each `CLItem` has a `name`, a one line `detail`, a `kind` and an `origin`. The origin tells a local, a name of the main source, a name of another module and a builtin apart, so that a host can put the likely names first:

* `cl_vm_members_at(vm, pos, &items)` lists the members of the expression that ends at `pos`: the fields and methods of its type, or what a module or a type declares. For a value, a function of its type is listed if it has a receiver or its first parameter takes the value (`fn P::twice(p P)`, called as `p.twice()`). `str::from_utf8(slice []byte)` is listed for the type only.
* `cl_vm_names_at(vm, pos, &items)` lists the names that can be used at `pos`: the locals and parameters of the function around it, what the main source declares and uses, and the builtins.

Source that is being typed usually does not parse. A host therefore compiles a copy without the unfinished part (`v.` as `v`) and asks at the end of the receiver.

`cl_vm_symbol_tokens(vm, &tokens)` lists every resolved name of the main source with its `CLItemKind`, for highlighting by meaning.

`cl_vm_symbol_hints(vm, &hints)` lists notes on the main source for an editor, sorted by position:

* `CL_HINT_LOCAL_TYPE`: the type inferred for each `x := expr`.
* `CL_HINT_SCOPE_EXIT`: each `return`, `break` and `continue` that waits for the fibers of a `scope` block before it leaves the block.
* `CL_HINT_PARAM_NAME`: the name of the parameter at each argument of a call to a function with two or more parameters. The name comes from the overload that the call picked. An argument that is a name ending in the name of the parameter gets no hint.
* `CL_HINT_PATTERN_LITERAL`: each string literal that is the pattern of `regex.compile` or the grammar of `peg.compile`, for an editor that compiles it ahead of the run.
* `CL_HINT_SWITCH_ELSE`: the `else` of each `switch` on a value of an error set that takes three names of the set or fewer, with those names.
* `CL_HINT_UNUSED_LOCAL` and `CL_HINT_UNUSED_USE`: the locals and `use`s that are never used, only after a compile without errors. A name that starts with `_` is not called unused. Neither is a name that is also written where the compiler did not look (a branch of `#if` that was not taken).

The language server `cyber-lsp` uses all of these functions.

### Checking a script without running it.
`cl_vm_validate` compiles a script against the current session and reports compile errors without running it. The VM is not reset. Locals and declarations persisted by earlier evals (`persist_main`) are visible to the script. Nothing that the script declares is kept for the next eval, including a method that it declares for a type of an earlier eval.

The script is compiled as part of the session, so `cl_vm_validate` accepts what the eval of the same script accepts: a private field of an earlier eval, a method for a type of an earlier eval. A module that the script loads for the first time (`use math`) is initialized by the next eval that runs.

The check uses the options of the last eval (`persist_main`, `deny_raw_ptrs`, `deny_spawn`, `deny_ffi`). Before the first eval they are all off, so eval a prelude with the session's config first.
```c
CLResultCode code = cl_vm_validate(vm, src);
if (code == CL_ERROR_COMPILE) {
    CLBytes summary = cl_vm_compile_error_summary(vm);
    printf("%.*s\n", (int)summary.len, summary.ptr);
    cl_vm_freeb(vm, summary);
}
```
`cl_vm_compile` and `cl_vm_compile_path` compile a whole program instead. They reset the VM first, like `cl_vm_reset`, so persisted state is gone afterwards.

### Limiting an eval.
A host that runs scripts it does not trust bounds the time, the stack and the memory of an eval:

* `cl_vm_interrupt(vm)` asks the running eval to stop at its next checkpoint (a loop back edge or a call). It is safe to call from another thread, for example from a wall clock timer. The eval returns `CL_ERROR_INTERRUPT` after unwinding like a panic, and the VM can be used again. Each eval clears an earlier request when it starts.
* `cl_vm_set_fuel(vm, fuel)` limits each following eval to `fuel` checkpoints. An eval that runs out returns `CL_ERROR_INTERRUPT`. Zero or less removes the limit. Unlike a timer, fuel gives the same result on every run. A native function of a standard module counts as the one call, however long it takes, except `matmul` of `numeric`, which takes one more checkpoint for each 128 multiplications.
* `cl_vm_set_stack_limit(vm, bytes)` caps the stack of the main thread and of the threads it spawns. The default is 128 MiB. A call that needs more panics with `Stack overflow.`
* `cl_vm_set_memory_limit(vm, bytes)` limits the memory that the VM holds through its allocator. An allocation of the script that does not fit panics with `OutOfMemory`. `cl_vm_memory_used(vm)` returns what the VM holds now. To give a script N bytes, a host sets the limit to `cl_vm_memory_used(vm) + N`.

```c
cl_vm_set_fuel(vm, 10 * 1000 * 1000);
cl_vm_set_memory_limit(vm, cl_vm_memory_used(vm) + 64 * 1024 * 1024);

CLEvalResult res;
CLResultCode code = cl_vm_eval(vm, src, &res);
if (code == CL_ERROR_INTERRUPT) {
    // The script ran out of fuel or `cl_vm_interrupt` was called.
}
```
A script has no access to these limits. An eval that is suspended at an `await` keeps the fuel that is left (see [Suspending an eval](#suspending-an-eval)).

## Module loader.
Set a module loader with `cl_vm_set_loader`.
The loader describes how a module is loaded when a `use` import statement triggers it:
```c
bool loader(CLVM* vm, CLSym* mod, CLBytes uri, CLLoaderResult* res) {
    if (uri.len == 6 && strncmp("my_mod", uri.ptr, 6) == 0) {
        const char* src = (
            "#[bind] fn add(a, b float) -> float\n"
            "#[bind] global my_global float\n"
            "\n"
            "type MyNode:\n"
            "  data float\n"
            "\n"
            "#[bind] fn MyNode::@init() -> MyNode\n"
            "#[bind] fn (&MyNode) @deinit()\n"
            "#[bind] fn (&MyNode) compute() -> float\n"
        );

        cl_mod_add_func(mod, CL_BYTES("add"), CL_BIND_FUNC(add));
        cl_mod_add_func(mod, CL_BYTES("MyNode.@init"), CL_BIND_FUNC(mynode_init));
        cl_mod_add_func(mod, CL_BYTES("MyNode.@deinit"), CL_BIND_FUNC(mynode_deinit));
        cl_mod_add_func(mod, CL_BYTES("MyNode.compute"), CL_BIND_FUNC(mynode_compute));
        cl_mod_add_global(mod, CL_BYTES("my_global"), CL_BIND_GLOBAL(&myglobal));

        res->src = CL_BYTES(src);
        return true;
    } else {
        // Fallback to the default module loader to load builtin modules such as `core`.
        return cl_default_loader(vm, mod, uri, res);
    }
}

int main() {
    //...
    cl_vm_set_loader(vm, loader);
    //...
}
```
The example above loads `my_mod`: it sets the function and global bindings of the module and returns its source code. Other modules are delegated to the default loader `cl_default_loader`, which knows how to load the builtin modules such as `core`.

### Checking bodies on use.
The standard modules check and generate the body of a function only when the program reaches it: through a call, a function value, a trait implementation or a destructor. A script that uses one function of `os` does not pay for the rest of the module, and an error in a body that the program does not reach is not reported. The same holds for the hooks of a type (`@init`, `@deinit`, `@copy`) and the functions that support a feature (fibers, scopes, borrow checks): a script that never starts a scope does not compile `Scope.@deinit`. A method that implements a trait is checked when the program makes a trait object of the type (`^Dyn[Trait]`). An instance of a template of these modules waits the same way: a script that calls `get()` of a `Box[str]` does not check the other overloads of `get` or the trait methods of `Box[str]`, and an error in them that depends on `str` is reported only where the script reaches them.

The standard modules also parse the body of a function only when the program reaches it. A syntax error in a body that the program does not reach is not reported by the run. Error recovery (`cyber check`, the language server) parses every body.

A loader can load its own module the same way with `cl_mod_lazy_bodies(mod)`. This suits a large library that is tested on its own. The script that the host evaluates and the modules without the call are checked whole. Error recovery (`cl_vm_set_error_recovery`) checks every body that is not an instance of a template, so an editor still reports the errors of a module that is loaded this way. The instances of its templates wait as in a run, so the editor and the run report the same errors. The tests of such a module can check every method that a compile makes for an instance (the other overloads of a method that is looked up, the methods that implement a trait) with `cl_vm_set_check_instances(vm, true)`. A method that nothing looks up is not made, so it is not checked either.

### Allowing modules.
A host that runs untrusted scripts decides which modules a script may import with a resolver, not with the loader. The loader is called once per module, when the module is first loaded, and gets only the module's name. `core` has already loaded `meta` before the script runs, and a refused `c` would also break `math`, which imports `c` itself.

The resolver set with `cl_vm_set_resolver` is called for every `use`. It gets the importing module (`curUri`) with the specifier (`uri`), so it can check only the imports of the script and pass the imports of the standard modules on to `cl_default_resolver`:
```c
bool resolver(CLVM* vm, CLResolverParams params, size_t* res_uri_len) {
    // The script is evaluated with the URI "main". An empty `curUri` resolves the script itself.
    if (params.curUri.len == 4 && strncmp(params.curUri.ptr, "main", 4) == 0) {
        if (!is_allowed(params.uri)) {
            return false;   // Compile error: Failed to resolve the module `c`.
        }
    }
    return cl_default_resolver(vm, params, res_uri_len);
}
```
The script's implicit import of `core` also reaches the resolver, with `curUri` `main` and `uri` `core`. An allow list must therefore contain `core`, or every eval fails. Before returning false, the resolver can give its own message with `clReportApiError`.

The compiler's own lookups of the builtin modules it needs (`c` for a module with `#[extern]` functions such as `math`, `meta`) do not call the resolver, so besides `core` it sees only the `use` declarations of the sources.

Modules to keep from an untrusted script include:

* `c`: raw memory and foreign calls.
* `os`: files and processes, when the host's loader provides it.
* `cy`: `cy.eval`, `cy.VM()` and `cy.repl` run code in a new VM that has none of the host's settings.
* `meta`: `meta.load` reads a file at compile time under the directory of the main source. `deny_ffi` rejects `meta.load`.

### Denying raw pointers.
A host that runs untrusted scripts can set `deny_raw_ptrs` in `CLEvalConfig` or `CLCompileConfig`. Any expression of a raw pointer type is then a compile error in every chunk that is not a standard module. The raw pointer types are `Ptr[T]`, `PtrSpan[T]` and an option of them. The error covers `as[Ptr[int]] 8`, `Ptr[int](8)`, `as[Ptr[int]] &x`, `alloc(int)` and `PtrSpan[int]{length: 4}`, so a script cannot read or write an arbitrary address.

The standard modules are `core`, `meta`, `math`, `cy`, `c`, `io`, `test`, `time`, `json`, `peg`, `regex`, `toon`, `path`, `random`, `retry`, `encoding`, `hash`, `url`, `term`, `glob`, `csv`, `binary`, `compress` and `toml`.

The same check applies to the bodies that a `const` or `#{}` evaluates at compile time. Slices, spans, maps, strings and borrows keep working. The core library uses raw pointers for them internally.

The default is false. The CLI does not set it.
```c
CLEvalConfig cfg = clDefaultEvalConfig();
cfg.deny_raw_ptrs = true;
cl_vm_evalx(vm, CL_BYTES("turn"), src, cfg, &res);
```

### Denying threads.
`spawn` runs a function on another thread, and a host function that this function calls runs on that thread too. A host whose functions only work on the thread of the eval sets `deny_spawn` in `CLEvalConfig` or `CLCompileConfig`. A `spawn` in a chunk that is not a [builtin module](#denying-c-ffi) is then a compile error. Fibers and `scope` blocks stay available, because they run on the thread of the eval.
```c
CLEvalConfig cfg = clDefaultEvalConfig();
cfg.deny_spawn = true;
```

### Denying C FFI.
A module allowlist does not keep a script from C. `math` imports `c`, so a script that may only `use math` can still declare `#[extern] fn getpid() -> i32` and call any symbol of the host process.

A host that runs untrusted scripts sets `deny_ffi` in `CLEvalConfig` or `CLCompileConfig`. The default is false. The CLI does not set it. With `deny_ffi`, the following are compile errors in every chunk that is not a builtin module (`core`, `meta`, `math`, `cy`, `c`, `io`, `test`, `time`, `json`, `peg`, `regex`, `toon`, `path`, `random`, `encoding`, `hash`, `term`, `csv`, `binary`, `compress`, `toml`):

* `#[extern]` on a function, a global or a function type (`#[extern] fn() -> i32`): '`#[extern]` is not allowed. The host disabled C FFI for this script (`deny_ffi`).' A `none` of an extern function type is a call to the null address.
* `use c`, under any alias: 'The module `c` is not allowed. The host disabled C FFI for this script (`deny_ffi`).' Its `#c.bind_lib` loads a library. Its `#c.include` and `#c.flag` add to the C compile of every extern function, including those of `math`.
* `meta.load`, which reads a file with the host's authority at compile time: '`meta.load` is not allowed. The host disabled C FFI for this script (`deny_ffi`), which also keeps it from reading files at compile time. Pass the file's contents to the script instead.'

Creating a `cy.VM` (`cy.eval`, `cy.VM()`) panics with '`cy.VM` is not allowed. The host disabled C FFI for this script (`deny_ffi`).' The reason is that the new VM has the default loader and none of the host's options.

The builtin modules keep their own extern functions, so `math.acos` still works. A module that the host's loader provides as Cyber source is not a builtin module and cannot declare extern functions either, unless the loader marks it as a part of the standard library with `cl_mod_std`.

A host that runs untrusted scripts sets all three options together with its resolver:
```c
CLEvalConfig cfg = clDefaultEvalConfig();
cfg.deny_raw_ptrs = true;
cfg.deny_spawn = true;
cfg.deny_ffi = true;
```

### Session reset.
A session (`persist_main`) keeps its locals, globals, functions and `use` imports across evals, and a compile error in one eval keeps them.

A panic drops the main locals and the values of the globals that hold heap values, and keeps the functions and imports. Using such a global then panics until a later eval declares it again.

Two failures drop everything: a failure of the first compile of a VM, and an allocation that fails in the compiler or while the main locals are carried over. The next `cl_vm_eval` or `cl_vm_validate` then starts from a reset VM, like `cl_vm_reset`. `cl_vm_reset_pending(vm)` returns true when that is the case. A host asks it after an eval that did not return `CL_SUCCESS`. When it returns true, the host sets the session up again and tells the writer of the scripts that the variables are gone.

### Allocation failure.
A host can give the VM its own allocator (`cl_vm_init_mem`, `cl_vm_initx`). When that allocator fails during an eval, the eval returns an error and the VM can be used again:

| Where | Result |
| -- | -- |
| In the compiler | `CL_ERROR_COMPILE`. The summary names `OutOfMemory`, or `WriteFailed` when the allocation was behind a text writer, or it is empty without memory for the report. The next eval starts from a reset VM, like `cl_vm_reset`: locals and declarations persisted by earlier evals (`persist_main`) are gone. |
| In the script | `CL_ERROR_PANIC` with `panic: OutOfMemory`. Without memory for the message or the stack trace of another panic, its message is replaced by `OutOfMemory` and its trace is empty. |
| After the run (the result value, the persisted locals) | `CL_ERROR_UNKNOWN`, with no summary. |

These functions report an allocation failure in their return value:

* A summary function returns the null string if there is no memory for the text.
* Creating a VM (`cl_vm_init`, `cl_vm_initx`, `cl_vm_init_mem`) returns NULL if the allocator fails, after giving back every block it took.
* `cl_vm_alloc` and `cl_vm_ensure_func_sig` return NULL.
* `cl_vm_allocb` returns the null string.
* `cl_symbol` and `cl_error` return -1.

A host function creates values with `cl_str_init`, `cl_astr_init`, `cl_ustr_init`, `cl_slice_init`, `cl_new_func_union`, `cl_lift`, `cl_array_empty` and `cl_map_empty`. When these functions cannot allocate, they return an empty string, an empty slice or the value 0. The host function then ends with `panic: OutOfMemory` when it returns, whatever it returns. A panic that it returns itself with `cl_thread_ret_panic` is kept.

After such a failure, the host does not use that value or put it in another value, and returns as soon as it can:
```c
CLRet make(CLThread* t) {
    CLstr* ret = cl_thread_ret(t, sizeof(CLstr));
    *ret = cl_str_init(t, CL_BYTES("hello"));
    // On an allocation failure `*ret` is empty and the call ends with `panic: OutOfMemory`.
    return CL_RET_OK;
}
```

To bound the memory of a script, use `cl_vm_set_memory_limit` and not an allocator that fails. A limit ends in `panic: OutOfMemory` only where the script grows its heap or a stack, and it never stops the compiler part way.

## Function binding.
A function binding describes how to load a `#[bind]` function.

### VM functions.
A VM function binding is created with `CL_BIND_FUNC()` and mapped to a module function name with `cl_mod_add_func`:
```c
// ...
cl_mod_add_func(mod, CL_BYTES("add"), CL_BIND_FUNC(add));
// ...
```

A VM function is a C function that the VM can call into. Because Cyber is statically typed, the function has to define its return value and its parameters by how much space they occupy on the stack:
```c
CLRet add(CLThread* t) {
    double* ret = cl_thread_ret(t, sizeof(double));
    double a = cl_thread_float(t);
    double b = cl_thread_float(t);
    *ret = a + b;
    return CL_RET_OK;
}
```
The parameters are read one by one in the order they are declared, each with the function of its type (`cl_thread_int`, `cl_thread_str`, ..., or `cl_thread_param` with a size). Each call moves on to the next parameter. `cl_thread_ret` may come before or after the parameters, but not in between, because it starts the parameters over from the first.

A `str` parameter is lent by the caller, like a `^T`: it is valid until the function returns, and the function does not release it. A string that the host keeps after it returns is copied with `cl_str_init` of its bytes. An option, a choice or a struct that holds only such values (`?str`, a struct of `str` fields) is lent the same way ([Passing arguments](#passing-arguments)). A `[]T` parameter is owned by the function, which releases it with `cl_slice_deinit`.

### Suspending an eval.
A host function that cannot answer at once returns a pending `Future` instead of blocking inside the call. Examples are a function that needs the user's approval and one that calls a slow tool. When the script awaits the future, the eval returns `CL_AWAIT`. The script is suspended with its stack, its locals and its remaining fuel intact. The host completes the future and calls `cl_vm_resume`:
```c
// #[bind] fn write_async(path str, text str) -> Future[!void]
CLRet write_async(CLThread* t) {
    CLValue* ret = cl_thread_ret(t, sizeof(CLValue));
    CLstr path = cl_thread_str(t);
    CLstr text = cl_thread_str(t);
    // ... remember the request as number `id` ...
    CLFuture* f = cl_future_new(t, cl_find_type(cl_thread_vm(t), CL_BYTES("Future[!void]")), id);
    *ret = (CLValue)(uintptr_t)f;
    return CL_RET_OK;
}

CLResultCode code = cl_vm_evalx(vm, uri, src, config, &res);
while (code == CL_AWAIT) {
    CLFuture* f = cl_vm_pending_future(vm);
    uint64_t id = cl_future_tag(f);        // The request this future belongs to.
    if (cancelled) {
        cl_vm_abandon(vm);                 // Like an interrupt. The VM takes the next eval.
        break;
    }
    if (approved) {
        cl_future_complete(vm, f, NULL);   // `!void` has no value to pass.
    } else {
        cl_future_complete_error(vm, f, cl_error(vm, CL_BYTES("Denied")));
    }
    code = cl_vm_resume(vm, &res);
}
```

A wrapper in the module source keeps the script API synchronous:
```cy
#[bind] fn write_async(path str, text str) -> Future[!void]

fn write(path str, text str) -> !void:
    return write_async(path, text).await()
```

* `cl_future_complete` copies the value, and the future owns it afterwards, as a return slot does. For a `Future[!U]` the value is the `U`.
* `cl_future_complete_error` completes a `Future[!U]` with an error. For a `Future[E!U]` it returns `false` for a name that is not in `E`.
* `cl_vm_resume` follows the rules of `cl_vm_evalx`. It returns `CL_AWAIT` again at the next `await`, and also when the pending future was not completed. The fuel is not refilled.
* A resume clears an interrupt request that arrived while the eval was suspended, as the start of an eval does. A wall clock timer therefore does not count the time the host waited.
* While an eval is suspended, `cl_vm_eval*`, `cl_vm_validate` and `cl_vm_compile*` return `CL_ERROR_SUSPENDED`. `cl_vm_reset` and `cl_vm_deinit` abandon the suspended eval first.
* `cl_vm_abandon` drops the suspended eval with the outcome of an interrupt: the main locals are gone, the declarations stay. The panic summary names the abandoned `await`.
* A script can start several requests before it waits. `cl_vm_pending_futures` returns the futures the suspended eval waits for: one for `await`, the whole list for `Future.wait_any`. Before the resume, the host completes any of them, in any order and more than one if it likes.
* Timers (`time.after`, `time.sleep` in a fiber, a [scope deadline](#scope-deadlines)) are completed by the VM, and they are not among the pending futures. An eval whose fibers wait only for timers sleeps in the VM instead of returning `CL_AWAIT`.
* When an eval waits for the host's futures and for timers, `cl_vm_next_timer` returns the nanoseconds until the next timer that can wake it. The host resumes the eval by then at the latest, even when it completed none of its futures. `CL_AWAIT` again means that the eval still waits.
* The host reads `cl_vm_next_timer` again after each resume, in a loop. A sleep of the host can end a few ms before the VM's clock reaches the timer (on Windows), and then the timer is not due yet.
* `cl_vm_next_timer` returns -1 when no timer can wake the eval. A pending future with the tag 0 (one of the script) is then never completed, and the host abandons the eval.
* While fibers wait for sockets (`net` in a fiber), the result of `cl_vm_next_timer` is at most 100 ms. A host that has nothing of its own to wait for calls `cl_vm_wait(vm, ns)` instead of sleeping. The call returns as soon as a socket is ready or a spawned thread is done, and the host resumes the eval then.
* The tag given to `cl_future_new` is the host's number for the request, read back with `cl_future_tag`. Futures that the host did not create have the tag 0. Find the request of a pending future by its tag and not by its pointer. A future that the script never awaits, or that is still pending when the eval ends, is freed like any other object, and its address can be given to the next future.
* The host does not have to keep future pointers. The exception is a host that completes a future the eval is not waiting for at that moment. It keeps the pointer and retains it with `cl_thread_retain`. It releases the pointer after it completed the future or when the eval ends with `CL_SUCCESS`. After a panic, an interrupt or `cl_vm_abandon`, the heap of the eval is already freed with the futures in it, so the host forgets its pointers without releasing them.
* All of these functions are called from the thread that runs the evals of the VM. A future is not completed from another thread.

The full program is `examples/libcyber/host_await.c`.

## Global binding.
A global binding describes how to load a `#[bind]` global:
```c
double myglobal = 234.0;

// ..
cl_mod_add_global(mod, CL_BYTES("my_global"), CL_BIND_GLOBAL(&myglobal));
// ..
```

## Type binding.
A type binding describes how to load a `#[bind]` type. The module's source declares the type with `#[bind]` and the loader answers with `cl_mod_add_type`:
```c
const char* src = (
    "#[bind] type MyNode:\n"
    "  data float\n"
);

// Use the declaration from the source. `CL_NULLID` generates a new type id.
cl_mod_add_type(mod, CL_BYTES("MyNode"), CL_BIND_DECL_TYPE(CL_NULLID));
```

There are three kinds of type bindings:

* `CL_BIND_DECL_TYPE(type_id)` uses the declaration from the source, with a predefined type id or with a generated one (`CL_NULLID`).
* `CL_BIND_CREATE_TYPE(create_fn)` calls a `CLCreateTypeFn` that creates the type from the declaration node. Returning `NULL` fails the compile.
* `CL_BIND_ALIAS_TYPE(resolve_fn)` calls a `CLResolveAliasFn` that returns the symbol that the name is an alias of.

A type that needs no host callback does not need `#[bind]`. Its methods can still be bound as [functions](#function-binding).

Types in Cyber have the same memory layout as C types, assuming that the member types are mapped correctly:

```cy
-- Cyber
type MyNode:
    data float
```

```c
// C
typedef struct MyNode {
    double data;
} MyNode;
```

A value made in Cyber has its padding zeroed: the bytes that no field covers are `0`. Such bytes follow a narrow field such as `byte`, or are the rest of an option payload or the rest of a `choice` after a smaller case. Reading the value word by word through a raw pointer or passing it to C sees the same bytes every time, not what was in the memory before.

# CLI.

* [Run program.](#run-program)
* [Check source.](#check-source)
* [Run tests.](#run-tests)
* [Help.](#help)
* [REPL.](#repl)
* [Format source.](#format-source)
* [Documentation.](#documentation)
* [JIT compiler.](#jit-compiler)

[^top](#table-of-contents)

## Run program.
Given the main source file, `cyber` compiles and runs a program in a VM:
```bash
cyber main.cy
cyber path/to/main.cy
```

There is no option that runs code given on the command line, as `python -c` or `perl -e` do. `cyber -e` and `cyber -c` stop with an error that asks for a file.

## Check source.
`cyber check` compiles files and the modules they import without running the program, and prints the compile errors in the same form as a run. Nothing else is printed when every file compiles:
```bash
cyber check main.cy          # Check one file.
cyber check src tools        # Check every `.cy` file under the directories.
```

Compile-time code still runs, as it does before a run: `const` initializers, `#{...}` and `#` statements. So `meta.log` prints, and a `use` of an `https://` URL downloads the module into the cache. Treat checking code that you do not trust like running it.

Each file is compiled on its own as a main file, so a directory of modules is checked module by module. A file that is named twice is checked once. A directory is searched like `cyber fmt` searches (see [Format source.](#format-source)). A named file is checked whatever its extension. Reading stdin is not supported: pass `/dev/stdin`.

The exit code is 1 when a file does not compile or cannot be read, or when a directory has no `.cy` file. It is 2 for a wrong argument.

A script named `check` without an extension is run as `cyber ./check`.

`cyber compile` also compiles without running, but it prints the bytecode. `cyber check` is meant for scripts, editors and coding agents that only need to know whether the code compiles.

## Run tests.
A test file gives named cases to `test.run`. Each case is a function that fails when it panics, as a failed assertion does, or returns an error:
```cy
use test

fn adds() -> !void:
    test.eq(4, 2 + 2)

fn parses() -> !void:
    test.eq(42, int.parse('42')!)

test.run({
    test.it('adds', adds),
    test.it('parses', parses),
})
```

`run` runs each case on a thread of its own, so a panic ends only its case, and prints a line per case and the counts. A failed case shows its message and the line of the test file where it failed. When a case failed, `run` panics at the end, so the exit code is 1. `eq` of values that take more than one line, such as structs, lists and texts with line breaks, shows the lines that differ.

`test.skip` leaves a case out and counts it. `test.only` runs the `only` cases and leaves out the rest, and the run fails at the end, so that an `only` does not pass in CI by accident. `test.on_main` runs a case on the main thread, for code that uses a `global` that holds heap values, which a spawned thread cannot read. A panic there ends the run. `test.bench` is a benchmark, which runs only with `-bench`. On WASI, which has no threads, every case runs on the main thread.

`cyber test` runs the test files, each in a process of its own, and sums up their counts:
```bash
cyber test                    # Every `*_test.cy` file under the current directory.
cyber test src tools/a.cy     # Under `src`, and `tools/a.cy` whatever its name.
cyber test -filter parse      # Only the cases whose name contains `parse`.
cyber test -bench             # The benchmarks too.
```

A directory is searched like `cyber fmt` searches, for files named `*_test.cy`. Each file's lines are printed under its path. A file that does not compile or panics outside a case fails alone, and the next file still runs. A file of top-level assertions without `test.run` passes when it exits with 0. The exit code is 1 when a file failed or no test file was found, and 2 for a wrong argument. One file also runs on its own, `cyber parse_test.cy`, with the same lines.

A script named `test` without an extension is run as `cyber ./test`.

## Help.
To see more options and commands, print the help screen:
```bash
cyber help

# These are aliases to the help command.
cyber -h
cyber --help
```

To print the version:
```bash
cyber version
cyber --version
```
Both write to stdout, so a script can capture them: `v=$(cyber --version)`. An option after the source file
belongs to the script: `cyber main.cy --version` runs `main.cy` with `--version` in `os.args()`.

## REPL.
By default, `cyber` starts a REPL:
```bash
cyber
> a := 123
> a * 2
`int` 246
```

Unlike conventional Cyber code, the REPL allows variable redeclarations:
```bash
> a := 'a is now a string'
> a
`str` 'a is now a string'
```

A type or a function can be declared again too. What earlier inputs made keeps the earlier declaration: a variable keeps the old type, and a function goes on calling the old function and taking the old type. Where the two types meet, the error says which one is the earlier:
```bash
> type P:
    | x int
    |
> fn sum(p P) -> int:
    | return p.x
    |
> type P:
    | x int
    | y int
    |
> sum(P{x: 1, y: 2})
CompileError: Expected argument `P`, found `P`, when calling `fn sum(P) -> int`. The expected `P` is from an earlier input. `P` was declared again since. Declare or make again what has the earlier one.
```

Top level variables are carried over to the next input by moving their values. A top level variable cannot have a borrow type such as `&T` or `[&]T`, because the borrow would keep pointing at the old location. Use an owned type, or declare the borrow inside a block:
```bash
> sp := [&]int{1, 2}
CompileError: A top level variable of the REPL cannot keep a borrow for later inputs: `sp` has the borrow type `[&]int`. Declare it inside a block, or use an owned type.
> sp := []int{1, 2}
```

A top level variable of the REPL does not move without `move`, because later inputs read it. Where a `NoCopy` value would move in a script, the REPL reports a compile error that says to write `move a` or to borrow. A member of a top level variable cannot be moved. After `move a`, later inputs cannot use `a` until they declare it again (`a := ...`):
```bash
> a := Array[str]{'x', 'y'}
> b := a
CompileError: Cannot copy `Array[str]`, a `NoCopy` type. The top level variable `a` of the REPL does not move without `move`: later inputs read it. Write `move a` to give it away (later inputs cannot use `a` then), or borrow it.
> b := move a
> a
CompileError: `a` was moved by an earlier input. Declare it again with `a := ...` to use the name.
```

When the first line of an input ends with `:`, the REPL automatically indents the next line. To reduce the indentation, provide an empty input. Once the indentation returns to the beginning, the entire code block is submitted for evaluation:
```bash
> if true:
    | print('hello!')
    | 
hello!
```

An attribute line such as `#[inline]` is held until the declaration it annotates is complete. A one line declaration after an attribute is submitted with an empty input:
```bash
> #[inline]
| fn one() -> int:
    | return 1
    | 
> one()
`int` 1
```

Later inputs can reference top level declarations such as imports, types, and functions:
```bash
> use random
> random.float()
`float` 0.3650744641604983
```

The session imports what a script run by `cyber` imports: the standard modules, files and urls. The path of a file is relative to the working directory, since the session is not a file:
```bash
> use os
> os.cwd()!
`str` '/home/user/project'
> use util 'lib/util.cy'
```

The session runs in a VM of its own, made by `cli.new_vm()`. Its variables, globals and types are not those of the script that started the REPL, and a panic resets the session only.

The variables and globals of an input live until the session ends, and their `@deinit` does not run then.

A panic frees the values of the variables and globals. The variables are gone, and a global that holds heap values has to be declared again ('Cannot use the global `xs`: an earlier panic freed its value. Declare it again, together with the functions that use it.'). A global like `n int` keeps its value.

```bash
> type Foo:
    | a int
    |
> f = Foo{a: 123}
> f.a
`int` 123
```

A later input can declare a method, a type function, a constant or a function template for a type of an earlier input. It works like one declared in the same source:
```bash
> fn (&Foo) twice() -> int:
    | return self.a * 2
    |
> fn Foo::make() -> Foo:
    | return Foo{a: 1}
    |
> f.twice() + Foo.make().twice()
`int` 248
```

* A method with the same name and other parameter types is another overload. The methods of the earlier inputs stay.
* A method with the signature of an earlier one is a compile error, as in one source: ``CompileError: `twice` has already been declared with the same function signature.`` A method is not replaced, because the code that was compiled before would keep calling the old body. To start over, declare the type again and then its methods. The new type hides the old one, and the values of the old type keep its methods.
* A member that is declared for a template type (`fn (&Box[]) get() -> T:`) also reaches the instances that earlier inputs made.
* `@deinit`, `@copy`, `@clone` and `@send` are declared with the type, because the code of the earlier inputs destroys, copies and sends the values of the type without them: ``CompileError: Cannot declare `@deinit` for `Foo` after the input that declares `Foo`. The code that the session compiled since then destroys, copies and sends a `Foo` without it. Declare the type again, together with `@deinit`.`` A script or a host puts the type and these methods in one source. The REPL submits a type block as one input, so a type with these methods cannot be declared in the REPL.
* An input that fails to compile leaves nothing in the type, so the method can be declared again.
* An instance of a template keeps what it found when it was expanded. A template that asks `meta.has_decl(T, 'twice')` does not see a `twice` that is declared after its instance for the type was made.

Records, slices, maps and optionals are shown with their contents. Nesting stops after a few levels and long containers are cut short:
```bash
> f
`Foo` {a: 123}
> []str{'a', 'b'}
`[]str` {'a', 'b'}
> Map[str, int]{a: 1}
`Map[str, int]` {'a': 1}
> ?int(none)
`?int` none
```

### REPL commands.
A line that starts with `.` and a command name is a command of the REPL. It is not Cyber code and is not evaluated. A command is read where an input starts, not inside a block:

| Command | |
|---|---|
| `.exit` | Leaves the REPL. |
| `.help` | Prints this list. |
| `.doc [topic]` | Prints a section of the manual, like [`cyber doc`](#documentation). `.doc` alone prints the topics, `.doc --api os` the functions of a module, `.doc --std os` its page. |
| `.which <expr>` | Shows the function that a call picks, or what a name is. |
| `.bc <function>` | Prints the bytecode of a function. |

`.which` compiles the expression against the session and does not run it. It shows the function that the outermost call picks out of the overloads:

* the first line of its declaration
* the instance, when it comes from a template
* the number of overloads, when there are several
* where it is declared
* its doc comment

Without a call it describes the name at the end of the expression. A compile error is printed as the answer:
```bash
> fn largest(a %T, b T) -> T:
    | return if (a > b) a else b
    |
> .which largest(1.5, 2.5)
fn largest(a %T, b T) -> T
  as fn largest[float](float, float) -> float
  at eval:1:1
> xs := []int{3, 1, 2}
> .which xs.sort()
fn (&Slice[]) sort()
  one of 2 overloads
  at core:2121:1
  Sorts in ascending order with `<`. The element type needs a `<` operator.
> .which xs
xs []int
```

`.bc` prints every compiled function of a name: the overloads, and the instances of a template that calls have made. The name is the function name alone (`len2`) or with its type (`Vec2.len2`):
```bash
> fn sq(x int) -> int:
    | return x * x
    |
> .bc sq
fn sq(int) -> int  (eval)
3:25 .chk_stk: ret=1, frame=6
3:28 .imul: %0 = %5 * %5
3:32 .ret: 
3:33 .trap: 
```

A script can ask the same of a `cy.VM`: `vm.which(code)` and `vm.bytecode(name)` return the text.

## Format source.
`cyber fmt` rewrites source files in one fixed style and prints the paths that changed. There are no options for the style.
```bash
cyber fmt main.cy            # Rewrite one file.
cyber fmt src examples       # Rewrite every `.cy` file under the directories.
cyber fmt --check src        # Write nothing. Print the paths that would change and exit with 1 if there are any.
cyber fmt --stdout main.cy   # Print the result instead of writing the file.
cat main.cy | cyber fmt      # Read stdin, write stdout.
```

The formatter changes whitespace only. It never joins or splits lines, and it never moves or rewrites a token or a comment:
```cy
-- Before.
use   math
nouns:=[]str{'World','mundo'}   -- Trailing comment.


for nouns |n|:
  print( 'Hello, %{n}!' )
  total+=n.len()*2

-- After.
use math
nouns := []str{'World', 'mundo'}   -- Trailing comment.

for nouns |n|:
    print('Hello, %{n}!')
    total += n.len() * 2
```

* Blocks are indented by 4 spaces. Tabs and other widths are converted.
* A line inside open brackets is indented 4 spaces from the line that opened the bracket. A line that starts with the closing bracket lines up with it. Other continuation lines, such as the right side of an operator, keep their indentation relative to the statement.
* Binary operators, `:=`, `->`, `=>` and assignments have one space on each side. Unary operators have none after them. An operator inside a range bound is kept as written: `a[i..i+n]`.
* A field default has one space on each side of `=` like an assignment: `x int=0` becomes `x int = 0`. `=` inside an attribute is kept as written: `#[extern='puts']` stays.
* There is no space inside brackets and none before `,` and `:`. There is one space after `,` and `:`.
* There is no space around `::`: `fn Email :: parse(s str)` becomes `fn Email::parse(s str)`.
* Any other run of spaces becomes one space, so columns that were aligned by hand are not kept. The gap before a trailing comment is kept.
* Trailing whitespace is removed, several blank lines become one, and the file ends with one new line.
* The contents of strings, including multi-line strings and the expressions in a string template, are not touched.

A file with a syntax error is reported as `path:line:col: error: message` and left alone. Before anything is written, the result is parsed again and compared with the original syntax tree and comments. If they differ, the file is left alone and an internal error is reported.

A directory search skips `zig-out`, `node_modules` and directories whose name starts with `.` (such as `.git` and `.zig-cache`). It does not follow symbolic links. A path that is named on the command line is always formatted.

A file or directory that cannot be read or written is reported as `path: error: Name`. The other files are still formatted, and the exit code is 1.

A file is rewritten in place, not replaced by a new file. A symbolic link stays a link and its target is rewritten. Hard links stay linked, and the permission bits are kept. A read-only file is reported as an error.

Hosts that embed `libcyber` call the same formatter with `cl_vm_format`. It returns one of these results:

* `CL_FORMAT_OK`
* `CL_FORMAT_SYNTAX_ERROR`: the source needs a fix. The message is `line:col: message`.
* `CL_FORMAT_INTERNAL_ERROR`: the formatter refused its own output. The source is fine and should be kept.
* `CL_FORMAT_NO_MEMORY`

## Documentation.
`cyber doc` prints this manual from the executable, so the text matches the `cyber` that prints it. It works offline and needs no files next to the executable:
```bash
cyber doc                 # Print the usage and the chapters with their section ids.
cyber doc optionals       # Print one section with its subsections.
cyber doc unwrap-or-panic
cyber doc --list          # Print every section id, indented by level.
cyber doc --for-agents    # Print a short guide for coding agents and the topic index.
cyber doc --api json      # Print the functions and types of the json module.
cyber doc --std json      # Print what the json module is for, its gotchas and programs that use it.
cyber doc --skill .claude/skills  # Write the guide as the agent skill `cyber-lang`.
```

A section id is the anchor of the section on the docs site: the heading text in lower case, with spaces replaced by `-` and with `.`, `/`, `$`, `[`, `]` and `#` removed. A repeated heading gets `-1`, `-2` and so on.

The heading text also works (`cyber doc 'Optionals.'`). A part of an id works when only one section contains it. Otherwise the matching ids are listed and the exit code is 1.

`cyber doc --for-agents` prints `docs/agent-guide.md` of the source tree: the differences from Python, the common methods, the modules, examples, and the compile errors whose message does not say the fix. It ends with the chapters and their section ids. A project that is written in Cyber can point its agent instructions (`AGENTS.md`, `CLAUDE.md`) at this command instead of keeping a copy of the guide.

`cyber doc --skill <dir>` writes the same guide as an agent skill in `<dir>/cyber-lang/`:

* `SKILL.md` holds the intro, the steps for running and checking code, the principles and "Write this, not that".
* `references/` holds the other sections, one file per topic. It also has `recipes.md` (whole programs for common tasks: files, arguments, other programs, JSON, CSV, logs, HTTP, threads) and `topics.md` for the section ids of this manual.

Agents that read skills (Claude Code, opencode and others that look in `.claude/skills/`) load `SKILL.md` when a task touches Cyber and read a reference only when they need it.

Give the skills directory of your agent, such as `.claude/skills` in a project or `~/.claude/skills` for every project. The directory must exist. Without a directory, `cyber doc --skill` prints `SKILL.md`.

A `cyber-lang` in the directory is replaced as a whole when an earlier `cyber doc --skill` wrote it (it has a `.cyber-skill` file), so run the command again after you update `cyber`. Another `cyber-lang` is left alone and the exit code is 1.

The repository has the `SKILL.md` of the source in `skills/cyber-lang/` (`cyber doc --skill --source`), for an agent that reads the repository before Cyber is installed. It has no version and no `references/`.

`cyber doc --api <module>` prints the functions of a module, then its types with their methods (`fn (&T) m(...)`) and type functions (`fn T::f(...)`). Each is printed with its signature and the first line of its doc. `cyber doc --api` lists the modules.

The source is `docs/api.json`, which `docs/gen-api-json.cy` makes from the module sources. The file is in the source tree and in the Zig package, so a host that embeds Cyber can read it at build time. Every entry has a `module` field to filter by. The docs site has the same API as `api.html`.

`cyber doc --std <module>` prints the page of a standard module from `docs/std`: what the module is for, what goes wrong and which [examples](https://github.com/soomtong/cyber/tree/master/examples) use it. `cyber doc --std` lists the modules. The docs site has the same pages under [Modules](std/README.md).

Since `doc` is a command, a script file named `doc` without an extension is run as `cyber ./doc`.

## JIT compiler.
The JIT compiler is not supported. Passing `-jit` (or `CL_JIT` through the embedding API) fails with a compile error. Use the default bytecode VM.

The JIT was an experiment that stitched together pregenerated machine code, a technique known as `copy-and-patch`. The machine code targeted the same runtime stack slots that the VM uses. The code generator of the JIT did not keep up with the current IR and bytecode, and the code was removed.

&nbsp;

&nbsp;