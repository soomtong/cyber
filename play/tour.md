# First steps

## Hello, Cyber

This tour teaches Cyber in small steps. Each step has a short text on the left and a program on the right. The program runs in your browser: press Run, or Ctrl+Enter in the editor. Change it and run it again. Nothing leaves the page.

The first half covers the basics. The second half models a small domain, a shop that takes orders, in a functional style: types that say what the domain allows, functions that turn one value into the next, errors as values, and dependencies as parameters.

A statement ends at the end of the line. A comment starts with two dashes. `print` writes one value and a newline. A string takes single or double quotes, and `%{...}` inside a string inserts the value of an expression.

> _Try it._ Change `name` and run the program. Then make the last line print `2 + 3 = 5` by computing the sum inside `%{...}`.

> _Background._ Cyber reads like Python, but it is statically typed and has no garbage collector. A program is compiled to bytecode and run by a virtual machine. On this page the virtual machine itself is compiled to WebAssembly, so the compiler that checks your program here is the same one that the `cyber` command runs.

```cy editor
-- A comment starts with two dashes.
print('Hello, World!')

name := 'Cyber'
print('Hello, %{name}!')
print('2 + 3 = ?')
```

```cy solution
-- A comment starts with two dashes.
print('Hello, World!')

name := 'Cyber'
print('Hello, %{name}!')
print('2 + 3 = %{2 + 3}')
```

```expect
Hello, World!
Hello, Cyber!
2 + 3 = 5
```

## Variables

`:=` declares a new variable and gives it the type of its value. `=` changes a variable that already exists. A variable keeps its type: once `count` is an `int`, it cannot hold a string.

```cy
count := 1          -- a new variable of the type int
count = 2           -- changes it
var ratio float = 1 -- declares it with a type that you name
```

Declaring the same name twice in one block is an error, and so is assigning to a name that was never declared. Both are reported before the program runs.

> _Try it._ The program does not compile. Read the error, then fix the line that it points to.

> _Background._ Why two operators? With one `=` for both, a misspelled name silently becomes a new variable, which is a classic bug in Python and shell scripts. In Cyber a typo is a compile error, because only `:=` can introduce a name. Cyber 0.3 was dynamically typed by default. The language became static in 0.4, and a type error now appears before a single line runs.

```cy editor fails
total := 0
total = total + 10
totl = total + 5
print(total)
```

```cy solution
total := 0
total = total + 10
total = total + 5
print(total)
```

```expect
15
```

## Numbers

`int` is a 64-bit integer and `float` is a 64-bit floating point number. They are separate types. Two integers give an integer, so `7 / 2` is `3`. When an expression mixes an `int` and a `float`, the `int` is converted and the result is a `float`. To go back, convert with `int(...)`.

```cy
print(7 / 2)        --> 3
print(7 / 2.0)      --> 3.5
print(int(3.9))     --> 3
print(2 ** 10)      --> 1024
```

A float always prints with a fraction: `5.0`, not `5`.

The shop of this tour keeps money as a whole number of cents. A float cannot hold `0.1` exactly, so sums of float prices drift. An `int` of cents is exact, and it becomes a float only when it is shown.

> _Try it._ Three items at 19.99 cost 59.97. The program prints `59`, because both sides of the division are integers. Make it print `59.97`.

> _Background._ An `int` that overflows does not wrap around silently. The program stops with the panic 'Integer overflow.', in every build mode. Zig in its safe modes and Swift make the same choice. A wrong number that travels on is harder to find than a stop at the place where it happened. Where you want wrapping, for a hash for example, ask for it by name: `a.wrapping_add(b)`. `a.checked_add(b)` gives `none` instead of a panic.

```cy editor
unit_cents := 1999
quantity := 3

total_cents := unit_cents * quantity
print(total_cents / 100)
```

```cy solution
unit_cents := 1999
quantity := 3

total_cents := unit_cents * quantity
print(total_cents / 100.0)
```

```expect
59.97
```

## Strings

A `str` is immutable UTF-8 text. Every method returns a new string. `len()` counts bytes and `count()` counts characters, which differ for text outside ASCII.

```cy
s := 'naïve café'
print(s.len())              --> 12
print(s.count())            --> 10
print(s.upper())            --> NAÏVE CAFÉ
print(s.replace('é', 'e'))  --> naïve cafe
print(s.contains('caf'))    --> true
```

`split` cuts a string into a list of strings, and `join` on a list puts them together again. Method names are snake_case: `starts_with`, `trim_left`, `pad_left`.

> _Try it._ Turn the title into a URL slug: lower case, with the words joined by `-`. The result is `the-quick-brown-fox`.

```cy editor
title := 'The Quick Brown Fox'

words := title.split(' ')
print(words.len())
print(words.join(' '))
```

```cy solution
title := 'The Quick Brown Fox'

words := title.lower().split(' ')
print(words.len())
print(words.join('-'))
```

```expect
4
the-quick-brown-fox
```

# Collections

## Lists

`[]T` is a list of values of one type. A literal is written with braces. Without a type in front, the list takes the type of its first element. An empty list needs the type.

```cy
nums := {3, 1, 2}           -- []int
names := []str{}            -- empty
names.append('ann')
names += 'bob'              -- the same as append
print(nums[0])              --> 3
print(nums.len())           --> 3
```

`for xs |x|:` visits each element, and `for xs |i, x|:` also gives the index. `sort()` and `reverse()` change the list in place. An index out of range is a panic, not a silent `none`: use `xs.get(i)` when the index may be missing.

There is no `map` or `filter` method and no list comprehension. Write a loop.

> _Try it._ Collect the even numbers into `evens` and print them joined by a comma: `4,8,10`.

```cy editor
nums := {7, 4, 8, 1, 10, 3}

evens := []int{}
for nums |n|:
    print(n)

print(evens.len())
```

```cy solution
nums := {7, 4, 8, 1, 10, 3}

evens := []int{}
for nums |n|:
    if n % 2 == 0:
        evens += n

parts := []str{}
for evens |n|:
    parts += '%{n}'
print(parts.join(','))
```

```expect
4,8,10
```

## Maps

`Map[K, V]` maps keys to values. In a literal, a bare name is a string key.

```cy
ages := Map[str, int]{ann: 31, bob: 25}
ages['cy'] = 3
print(ages['ann'])              --> 31
print(ages.contains('dan'))     --> false
print(ages.size())              --> 3
```

`m[k]` panics when the key is missing. `m.get(k)` returns an optional, and `?else` gives a default when it is empty. That makes the usual counting loop one line.

A map is iterated in hash order, not in the order of insertion. When the order matters, take the keys, sort them, and look each one up.

> _Try it._ Count how often each word occurs. Then print the words in alphabetical order with their counts, one `word: n` per line.

```cy editor
text := 'the cat and the hat and the bat'

counts := Map[str, int]{}
for text.split(' ') |w|:
    counts[w] = 1

keys := counts.keys()
for keys |k|:
    print('%{k}: %{counts[k]}')
```

```cy solution
text := 'the cat and the hat and the bat'

counts := Map[str, int]{}
for text.split(' ') |w|:
    counts[w] = (counts.get(w) ?else 0) + 1

keys := counts.keys()
keys.sort()
for keys |k|:
    print('%{k}: %{counts[k]}')
```

```expect
and: 2
bat: 1
cat: 1
hat: 1
the: 3
```

# Control flow

## Conditions

A block starts after a colon and is indented. An `else` with a condition is written `else cond:`. There is no `elif` and no `else if`.

```cy
if n < 0:
    print('negative')
else n == 0:
    print('zero')
else:
    print('positive')
```

A condition must be a `bool`. A number, a string or a list is never true or false by itself: write `xs.len() > 0`, not `if xs:`. Logic is spelled `and`, `or` and `not`.

An `if` can also be an expression. The parentheses around its condition are required:

```cy
label := if (n % 2 == 0) 'even' else 'odd'
```

> _Try it._ Finish FizzBuzz for 1 to 15: `Fizz` for a multiple of 3, `Buzz` for a multiple of 5, `FizzBuzz` for both, and the number otherwise.

> _Background._ Why no truthiness? In a script, `if count:` often hides the question that was meant: is it zero, is it missing, is it empty? Cyber makes you write the question. A missing value has its own type, the optional `?T`, which a later step covers.

```cy editor
for 1..=15 |i|:
    if i % 3 == 0:
        print('Fizz')
    else:
        print(i)
```

```cy solution
for 1..=15 |i|:
    if i % 15 == 0:
        print('FizzBuzz')
    else i % 3 == 0:
        print('Fizz')
    else i % 5 == 0:
        print('Buzz')
    else:
        print(i)
```

```expect
1
2
Fizz
4
Buzz
Fizz
7
8
Fizz
Buzz
11
Fizz
13
14
FizzBuzz
```

## Loops

`while cond:` runs while the condition holds, and `while:` alone runs until a `break`. `for` walks a range or a collection.

```cy
for 0..3 |i|:       -- 0, 1, 2: the end is excluded
    print(i)
for 1..=3 |i|:      -- 1, 2, 3: the end is included
    print(i)
for 3..>0 |i|:      -- 3, 2, 1: counts down
    print(i)
```

`break` leaves the loop and `continue` starts the next round.

> _Try it._ The Collatz rule: halve an even number, and replace an odd number `n` by `3 * n + 1`. Count the steps until `n` is 1. Starting from 27 it takes 111 steps.

```cy editor
n := 27
steps := 0

while n != 1:
    n = n / 2
    steps += 1

print(steps)
```

```cy solution
n := 27
steps := 0

while n != 1:
    if n % 2 == 0:
        n = n / 2
    else:
        n = 3 * n + 1
    steps += 1

print(steps)
```

```expect
111
```

## Switch

`switch` compares one value with several cases. A case can list more than one value, and `else` takes the rest. There is no fall-through.

```cy
switch day:
    case 'sat', 'sun':
        print('weekend')
    else:
        print('weekday')
```

A `switch` is also an expression. Each case gives a value after `=>`:

```cy
size := switch n:
    case 0 => 'none'
    case 1 => 'one'
    else => 'many'
```

> _Try it._ Make `days` return the number of days of a month: 30 for months 4, 6, 9 and 11, 28 for month 2, and 31 otherwise.

```cy editor
fn days(month int) -> int:
    return switch month:
        case 2 => 28
        else => 31

for {1, 2, 4, 11, 12} |m|:
    print('%{m}: %{days(m)}')
```

```cy solution
fn days(month int) -> int:
    return switch month:
        case 2 => 28
        case 4, 6, 9, 11 => 30
        else => 31

for {1, 2, 4, 11, 12} |m|:
    print('%{m}: %{days(m)}')
```

```expect
1: 31
2: 28
4: 30
11: 30
12: 31
```

# Functions

## Pure functions

A function is declared with `fn`. Parameter types and the return type are written out. Parameters of the same type can share it: `a, b int`. A function without `->` returns nothing.

```cy
fn add(a, b int) -> int:
    return a + b

fn greet(name str):
    print('Hello, %{name}!')
```

A function is declared at the top level, in any order: a call can come before the declaration. A call that returns a value must use it. To drop the value on purpose, write `_ = f()`.

A function cannot read a local variable of the code around it. Everything it works with comes in through its parameters. A function that also has no other effect, no printing and no global, is pure: the same arguments always give the same result. Such a function is easy to test and safe to reuse, so keep the rules of your domain in pure functions and do the printing at the edge.

> _Try it._ `discounted` should take `percent` off a total in cents. The program then prints `1000`, `900` and `4497`. Integer division drops the fraction of a cent.

> _Background._ Types are inferred inside a function body, but not across functions. A signature is a promise that the compiler checks on both sides, so an error is reported at the call that breaks the promise and not somewhere deep inside the function. The compiler does not check that a function is pure. A function can still print or change a global. Purity is a habit that the language makes easy, not a rule that it enforces.

```cy editor
fn line_total(unit_cents, quantity int) -> int:
    return unit_cents * quantity

fn discounted(total, percent int) -> int:
    return total

print(line_total(250, 4))
print(discounted(1000, 10))
print(discounted(line_total(1999, 3), 25))
```

```cy solution
fn line_total(unit_cents, quantity int) -> int:
    return unit_cents * quantity

fn discounted(total, percent int) -> int:
    return total * (100 - percent) / 100

print(line_total(250, 4))
print(discounted(1000, 10))
print(discounted(line_total(1999, 3), 25))
```

```expect
1000
900
4497
```

## Functions as values

A function is a value. It can be stored in a list, passed to another function and returned. Its type is written like its signature: `fn(int) -> int`. A type alias gives that a name of the domain.

```cy
type Rule = fn(int) -> int      -- a pricing rule: a total in, a total out
```

A lambda is a function without a name. Where the type is known, such as an argument or an element of a `[]Rule`, the short form `|t| t + 500` is enough. Elsewhere, write the types: `fn(t int) -> int => t + 500`.

```cy
names := {'bob', 'Ann', 'cy'}
names.sort(|a, b| a.lower() < b.lower())
```

A lambda that uses a local variable of the code around it is a closure. It copies the variable when it is created and does not see a later change. A closure carries those copies with it, so its type is `Func[fn(int) -> int]`. A plain `fn(int) -> int`, such as `Rule`, holds only a function that captures nothing.

There is no `map`, `filter` or `reduce` method on a list. A loop that feeds each result into the next step does the work of a fold.

> _Try it._ `apply_all` should run the total through each rule in turn, the result of one rule being the input of the next. The program then prints `4100` and `5400`: ten percent off, then 500 cents of shipping below 5000.

> _Background._ Small functions that are combined into larger ones are the main tool of functional design: a pricing policy here is a list of rules, not a class with a method for each case. Capture by copy belongs to the same idea. In Python, closures made in a loop all see the last value of the loop variable, because they share it. In Cyber each closure keeps the value from the moment it was made. To share on purpose, declare the variable as a reference (`count := ^0`).

```cy editor
type Rule = fn(int) -> int

fn ten_off(total int) -> int:
    return total * 90 / 100

fn apply_all(total int, rules []Rule) -> int:
    return total

rules := []Rule{ten_off, |t| if (t >= 5000) t else t + 500}
print(apply_all(4000, rules))
print(apply_all(6000, rules))
```

```cy solution
type Rule = fn(int) -> int

fn ten_off(total int) -> int:
    return total * 90 / 100

fn apply_all(total int, rules []Rule) -> int:
    result := total
    for rules |rule|:
        result = rule(result)
    return result

rules := []Rule{ten_off, |t| if (t >= 5000) t else t + 500}
print(apply_all(4000, rules))
print(apply_all(6000, rules))
```

```expect
4100
5400
```

# Modeling a domain

## Records

The next steps model a small domain, a shop that takes orders, with types. The aim is code that reads like the words of the people who run the shop, and types that do not let a wrong value in.

`type Name:` declares a struct with one field per line. It is an "and" type: an order line is a product and a quantity and a unit price. A value is made with `Name{field: value}`, and a field can have a default.

```cy
type Line:
    product str
    qty     int = 1
    unit    int         -- cents
```

A struct is a value, not an object with an identity. Assigning it copies it: `b := a` gives `b` its own fields. So a function that "changes" a line takes the line and returns a new one, and the caller's value stays as it was.

A method names its receiver in parentheses before the method name and uses `self` inside: `fn (&Line) total() -> int`. `&Line` reads the value and can change a plain field such as a number. `&&Line` is for a method that replaces a string or grows a list.

> _Try it._ `with_qty` should return a copy of the line with another quantity. The program then prints `1 5` and `1250`: the line `a` still has the quantity 1.

> _Background._ Records and the choices of the next step are the two building blocks of "Domain Modeling Made Functional" by Scott Wlaschin: a record holds all of its parts, a choice holds one of its cases. Because a struct is copied and has no hidden shared state, a value that you hold cannot change behind your back, which is what immutability buys in a functional language.

```cy editor
type Line:
    product str
    qty     int = 1
    unit    int

fn (&Line) total() -> int:
    return self.qty * self.unit

fn with_qty(line Line, qty int) -> Line:
    return line

a := Line{product: 'W1', unit: 250}
b := with_qty(a, 5)
print('%{a.qty} %{b.qty}')
print(b.total())
```

```cy solution
type Line:
    product str
    qty     int = 1
    unit    int

fn (&Line) total() -> int:
    return self.qty * self.unit

fn with_qty(line Line, qty int) -> Line:
    return Line{product: line.product, qty: qty, unit: line.unit}

a := Line{product: 'W1', unit: 250}
b := with_qty(a, 5)
print('%{a.qty} %{b.qty}')
print(b.total())
```

```expect
1 5
1250
```

## Choices

An `enum` is a type with a fixed set of named cases. A case can carry a value, its payload. Such a type is called a choice. It is an "or" type: a payment is cash, or a card, or a voucher, and never two of them.

```cy
type Payment enum:
    case cash
    case card    Card
    case voucher str        -- the code

type Card:
    brand str
    last4 str
```

A value is made by naming the case: `Payment.card({brand: 'Visa', last4: '4242'})`. Where the type is known, the short form `.cash` is enough.

A `switch` on a choice captures the payload between bars. It must cover every case, or have an `else`. When the shop starts to take a new kind of payment, you add a case, and the compiler points at each `switch` that does not handle it yet.

> _Try it._ The shop now takes bank transfers. Add a case `transfer` with the name of the bank as a `str`, and handle it in `describe`. The last line then prints `transfer from Acme Bank`.

> _Background._ A choice is a tagged union, the sum type of ML and F#. It replaces two habits of scripts: a dictionary with a `'kind'` key, and a struct with a field for every case of which most are empty. Both let a case go unhandled until the program meets it at run time. The optional `?T` and the result `!T` of the later steps work the same way: a value is one of two cases, and you must say what happens in each.

```cy editor fails
type Payment enum:
    case cash
    case card    Card
    case voucher str

type Card:
    brand str
    last4 str

fn describe(p Payment) -> str:
    switch p:
        case .cash:
            return 'cash'
        case .card |c|:
            return '%{c.brand} card ending in %{c.last4}'
        case .voucher |code|:
            return 'voucher %{code}'

print(describe(.cash))
print(describe(Payment.card({brand: 'Visa', last4: '4242'})))
print(describe(Payment.transfer('Acme Bank')))
```

```cy solution
type Payment enum:
    case cash
    case card     Card
    case voucher  str
    case transfer str

type Card:
    brand str
    last4 str

fn describe(p Payment) -> str:
    switch p:
        case .cash:
            return 'cash'
        case .card |c|:
            return '%{c.brand} card ending in %{c.last4}'
        case .voucher |code|:
            return 'voucher %{code}'
        case .transfer |bank|:
            return 'transfer from %{bank}'

print(describe(.cash))
print(describe(Payment.card({brand: 'Visa', last4: '4242'})))
print(describe(Payment.transfer('Acme Bank')))
```

```expect
cash
Visa card ending in 4242
transfer from Acme Bank
```

## Wrapped values

A customer number and an order number are both integers, but they are not the same thing. A struct with one field written in parentheses, a newtype, gives each its own type. It costs nothing at run time, and the compiler no longer lets one stand in for the other.

```cy
type CustomerId(int)
type OrderId(int)

c := CustomerId{7}
print(c.0)          --> 7: the wrapped value
```

A newtype compares with `==`, but it has no arithmetic and no ordering unless you ask for them. `with Ops[...]` lists the ones that make sense for the value: money adds, but two amounts do not multiply into an amount, and ids do not add at all.

```cy
type Cents(int):
    with Ops[`+`, `<`]
```

> _Try it._ The program does not compile: an order id is passed where a customer id is expected. Read the error, then pass the right value. The program then prints `orders of customer 7` and `Cents{2249}`.

> _Background._ Wlaschin calls the opposite habit "primitive obsession": when every id, amount and code is an `int` or a `str`, the compiler cannot tell them apart and a swapped argument compiles. Wrapping each concept of the domain in its own type moves that mistake from run time to compile time, and the signature `fn orders_of(c CustomerId)` now says what it takes in the language of the domain.

```cy editor fails
type CustomerId(int)
type OrderId(int)

type Cents(int):
    with Ops[`+`, `<`]

fn orders_of(c CustomerId) -> str:
    return 'orders of customer %{c.0}'

customer := CustomerId{7}
order := OrderId{7}
print(orders_of(order))
print(Cents{250} + Cents{1999})
```

```cy solution
type CustomerId(int)
type OrderId(int)

type Cents(int):
    with Ops[`+`, `<`]

fn orders_of(c CustomerId) -> str:
    return 'orders of customer %{c.0}'

customer := CustomerId{7}
order := OrderId{7}
print(orders_of(customer))
print(Cents{250} + Cents{1999})
```

```expect
orders of customer 7
Cents{2249}
```

## Illegal states

A rule of the shop: a password reset link goes only to an email address that was verified. The usual model is a struct with an address and a flag, and an `if` in every function that must respect the rule. Forget one `if` and the rule is broken.

```cy
type Contact:
    email    str
    verified bool       -- every user of `email` must remember to check this
```

The other way is to give each state its own type, so that a broken rule does not compile:

```cy
type Email enum:
    case unverified str
    case verified   Verified

type Verified(-str)

fn send_reset(to Verified):
    print('reset link sent to %{to.0}')
```

`send_reset` takes a `Verified`. There is no way to call it with an unverified address, and it needs no check inside. The `-` makes the field private: another module can hold a `Verified` and pass it on, but it can neither make one nor read the field. The only way to get one is through `verify`.

> _Try it._ `verify` should turn an unverified address into a verified one when the code is 1234, and return the value unchanged otherwise. The program then sends one reset link and reports that the other address is still unverified.

> _Background._ "Make illegal states unrepresentable" is a phrase of Yaron Minsky that Wlaschin's book builds on. Each `bool` flag doubles the states that a value can be in, and most of the combinations mean nothing. A choice lists only the states that exist. The function that moves a value from one state to the next (`verify`) is then the one place where the rule lives.

```cy editor
type Email enum:
    case unverified str
    case verified   Verified

type Verified(-str)

fn verify(e Email, code int) -> Email:
    return e

fn send_reset(to Verified):
    print('reset link sent to %{to.0}')

fn reset(e Email):
    switch e:
        case .verified |v|:
            send_reset(v)
        case .unverified |addr|:
            print('%{addr} is still unverified')

reset(verify(Email.unverified('ann@example.com'), 1234))
reset(verify(Email.unverified('bob@example.com'), 9999))
```

```cy solution
type Email enum:
    case unverified str
    case verified   Verified

type Verified(-str)

fn verify(e Email, code int) -> Email:
    switch e:
        case .unverified |addr|:
            if code == 1234:
                return Email.verified(Verified{addr})
            return e
        case .verified:
            return e

fn send_reset(to Verified):
    print('reset link sent to %{to.0}')

fn reset(e Email):
    switch e:
        case .verified |v|:
            send_reset(v)
        case .unverified |addr|:
            print('%{addr} is still unverified')

reset(verify(Email.unverified('ann@example.com'), 1234))
reset(verify(Email.unverified('bob@example.com'), 9999))
```

```expect
reset link sent to ann@example.com
bob@example.com is still unverified
```

## Optionals

A value that may be missing has the type `?T`. `none` is the empty optional. An `int` is never `none`: only a `?int` can be, so the compiler knows every place where a value may be missing.

There are three ways to get the value out:

```cy
var found ?int = none

if found |v|:               -- runs with v when there is a value
    print(v)
n := found ?else -1         -- a default when it is empty
m := found.?                -- panics when it is empty
```

Many methods return optionals: `s.index(sub)`, `xs.get(i)`, `m.get(k)`, `xs.pop()`.

> _Try it._ Make `first_long` return the first word with more than 5 characters, or `none`. The program then prints `found banana` and `nothing`.

> _Background._ The `none` of Cyber 0.3 was a value that any variable could hold, like `None` in Python or `null` in Java, and a forgotten check failed at run time. Option types arrived in 2024, and the bare `none` value was removed a month later. The form `if opt |v|:` comes from Zig.

```cy editor
fn first_long(words []str) -> ?str:
    return none

if first_long({'kiwi', 'banana', 'cherry'}) |w|:
    print('found %{w}')
print(first_long({'kiwi', 'fig'}) ?else 'nothing')
```

```cy solution
fn first_long(words []str) -> ?str:
    for words |w|:
        if w.count() > 5:
            return w
    return none

if first_long({'kiwi', 'banana', 'cherry'}) |w|:
    print('found %{w}')
print(first_long({'kiwi', 'fig'}) ?else 'nothing')
```

```expect
found banana
nothing
```

## Traits

A trait is a set of methods that a type promises to have. A type takes a trait with a `with` line and then declares the methods. A function that works for every such type takes a `&Dyn[Trait]`, and the call picks the method of the actual type at run time.

```cy
type Shape trait:
    fn area() -> float

type Circle:
    with Shape
    r float

fn (&Circle) area() -> float:
    return 3.14 * self.r * self.r
```

The builtin trait `Display` has one method, `text() -> str`. A type that implements it prints as that text, in `print` and inside `%{...}`.

> _Try it._ Give `Rect` the trait `Shape`, so that `describe(&r)` compiles. The program then prints `area 12.56` and `area 6.0`.

> _Background._ A trait is nominal: a type has it only when it says so with `with`. Go takes the opposite side, where any type with the right methods fits an interface. The nominal rule means that a method that happens to be called `text` never changes how a type prints by accident.

```cy editor fails
type Shape trait:
    fn area() -> float

type Circle:
    with Shape
    r float

fn (&Circle) area() -> float:
    return 3.14 * self.r * self.r

type Rect:
    w float
    h float

fn (&Rect) area() -> float:
    return self.w * self.h

fn describe(s &Dyn[Shape]):
    print('area %{s.area()}')

c := Circle{r: 2}
r := Rect{w: 2, h: 3}
describe(&c)
describe(&r)
```

```cy solution
type Shape trait:
    fn area() -> float

type Circle:
    with Shape
    r float

fn (&Circle) area() -> float:
    return 3.14 * self.r * self.r

type Rect:
    with Shape
    w float
    h float

fn (&Rect) area() -> float:
    return self.w * self.h

fn describe(s &Dyn[Shape]):
    print('area %{s.area()}')

c := Circle{r: 2}
r := Rect{w: 2, h: 3}
describe(&c)
describe(&r)
```

```expect
area 12.56
area 6.0
```

# Errors

## Errors are values

Cyber has no exceptions. A function that can fail returns `!T`: either a value of the type `T` or an error. It fails with `return error.Name`.

```cy
fn half(n int) -> !int:
    if n % 2 != 0:
        return error.Odd
    return n / 2
```

The caller must do something with the result. There are three ways:

```cy
a := half(8)!                   -- pass the error on to my own caller
b := half(7) !else 0            -- use a default
c := half(7) !else |err|:       -- handle it: the block must leave
    print('failed: %{err}')
    return
```

Using a `!int` as if it were an `int` is a compile error, so a failure cannot be overlooked.

This fits the domain types of the last steps. A quantity of the shop is from 1 to 100. Wrap it in a newtype and give the type one function that makes it, which checks the rule and can fail. Whoever holds a `Quantity` then knows that it is valid, and no other function has to check again.

> _Try it._ `Quantity.create` accepts everything. Make it fail with `error.TooSmall` below 1 and with `error.TooLarge` above 100. The program then accepts 3 and rejects 0 and 500.

> _Background._ Cyber 0.3 had `throw` and `try ... catch`. With an exception, any call may leave the function, and you cannot see which. With a result, every point where control can leave is marked by a `!` in the source, as with the error unions of Zig. A function that makes a checked value is called a smart constructor. The idea behind it is "parse, don't validate": check the raw input once, at the edge, and keep the proof of the check in the type.

```cy editor
type Quantity(-int)

fn Quantity::create(n int) -> !Quantity:
    return Quantity{n}

fn show(n int) -> str:
    q := Quantity.create(n) !else |err|:
        return '%{n}: rejected, %{err}'
    return '%{n}: ok, %{q.0}'

print(show(3))
print(show(0))
print(show(500))
```

```cy solution
type Quantity(-int)

fn Quantity::create(n int) -> !Quantity:
    if n < 1:
        return error.TooSmall
    if n > 100:
        return error.TooLarge
    return Quantity{n}

fn show(n int) -> str:
    q := Quantity.create(n) !else |err|:
        return '%{n}: rejected, %{err}'
    return '%{n}: ok, %{q.0}'

print(show(3))
print(show(0))
print(show(500))
```

```expect
3: ok, 3
0: rejected, error.TooSmall
500: rejected, error.TooLarge
```

## The railway

An error set lists the ways in which a part of the domain can fail. A function that returns `OrderError!T` can fail only with those names, and a name that is not in the set is a compile error. Inside such a function the short form `.BadQuantity` is enough.

```cy
type OrderError error:
    case NoCustomer
    case UnknownProduct
    case BadQuantity

fn check_qty(n int) -> OrderError!int:
    if n < 1 or n > 100:
        return .BadQuantity
    return n
```

Small checks combine into a larger one with `!`. Each `!` gives the value when the step worked and leaves the function with the error when it did not, so the steps after a failure do not run. The code reads as the path where everything goes well, and the failures travel beside it.

A `switch` on an error set must cover every name, like a `switch` on a choice. The function that turns an error into a message for the customer cannot forget one.

> _Try it._ `validate` checks the customer and the product but takes the quantity as it comes. Run it through `check_qty` as well. The last order is then rejected with `the quantity must be from 1 to 100`.

> _Background._ Wlaschin calls this railway-oriented programming: a function that can fail has one track in and two tracks out, success and failure, and a workflow is built by joining such functions so that a failure switches to the second track and stays there. In F# the joint is `Result.bind`. In Cyber it is the `!` after the call. Error sets came with 0.5.5, after a misspelled `error.NotFoud` in a comparison compiled into a branch that never ran.

```cy editor
type OrderError error:
    case NoCustomer
    case UnknownProduct
    case BadQuantity

type Order:
    customer str
    product  str
    qty      int

fn check_customer(name str) -> OrderError!str:
    if name.trim().len() == 0:
        return .NoCustomer
    return name.trim()

fn check_product(code str) -> OrderError!str:
    if code.starts_with('W') or code.starts_with('G'):
        return code
    return .UnknownProduct

fn check_qty(n int) -> OrderError!int:
    if n < 1 or n > 100:
        return .BadQuantity
    return n

fn validate(customer, product str, qty int) -> OrderError!Order:
    return Order{
        customer: check_customer(customer)!,
        product: check_product(product)!,
        qty: qty,
    }

fn explain(e OrderError) -> str:
    return switch e:
        case .NoCustomer => 'the customer has no name'
        case .UnknownProduct => 'there is no such product'
        case .BadQuantity => 'the quantity must be from 1 to 100'

fn report(customer, product str, qty int):
    order := validate(customer, product, qty) !else |e|:
        print('rejected: %{explain(e)}')
        return
    print('accepted: %{order.qty} x %{order.product} for %{order.customer}')

report('Ann', 'W1234', 2)
report('  ', 'W1234', 2)
report('Bob', 'X999', 2)
report('Cy', 'G123', 0)
```

```cy solution
type OrderError error:
    case NoCustomer
    case UnknownProduct
    case BadQuantity

type Order:
    customer str
    product  str
    qty      int

fn check_customer(name str) -> OrderError!str:
    if name.trim().len() == 0:
        return .NoCustomer
    return name.trim()

fn check_product(code str) -> OrderError!str:
    if code.starts_with('W') or code.starts_with('G'):
        return code
    return .UnknownProduct

fn check_qty(n int) -> OrderError!int:
    if n < 1 or n > 100:
        return .BadQuantity
    return n

fn validate(customer, product str, qty int) -> OrderError!Order:
    return Order{
        customer: check_customer(customer)!,
        product: check_product(product)!,
        qty: check_qty(qty)!,
    }

fn explain(e OrderError) -> str:
    return switch e:
        case .NoCustomer => 'the customer has no name'
        case .UnknownProduct => 'there is no such product'
        case .BadQuantity => 'the quantity must be from 1 to 100'

fn report(customer, product str, qty int):
    order := validate(customer, product, qty) !else |e|:
        print('rejected: %{explain(e)}')
        return
    print('accepted: %{order.qty} x %{order.product} for %{order.customer}')

report('Ann', 'W1234', 2)
report('  ', 'W1234', 2)
report('Bob', 'X999', 2)
report('Cy', 'G123', 0)
```

```expect
accepted: 2 x W1234 for Ann
rejected: the customer has no name
rejected: there is no such product
rejected: the quantity must be from 1 to 100
```

## The try block

When several calls can fail and you handle them the same way, write them in a `try:` block with `!` after each call. The first failure jumps to the `else |err|:` block.

```cy
try:
    a := half(8)!
    b := half(a)!
    print(b)
else |err|:
    print('failed: %{err}')
```

Only the `!` that are written in the body go to the `else` block. A `try` does not catch everything that goes wrong inside the functions that it calls.

A `panic` is something else: it is for a bug, such as an index out of range or `panic('unreachable')`. It cannot be caught, and it ends the program with a stack trace.

> _Try it._ Sum the numbers of `fields` in a `try` block. The second list has a field that is not a number: print `bad input: error.InvalidCharacter` for it instead of a total. Run the program as it is first to see what an unhandled error looks like.

```cy editor fails
fn total(fields []str) -> !int:
    sum := 0
    for fields |f|:
        sum += int.parse(f)!
    return sum

print('total %{total({'4', '5', '6'})!}')
print('total %{total({'4', 'x', '6'})!}')
```

```cy solution
fn total(fields []str) -> !int:
    sum := 0
    for fields |f|:
        sum += int.parse(f)!
    return sum

try:
    print('total %{total({'4', '5', '6'})!}')
    print('total %{total({'4', 'x', '6'})!}')
else |err|:
    print('bad input: %{err}')
```

```expect
total 15
bad input: error.InvalidCharacter
```

# Dependencies

## Dependencies as parameters

A workflow of the domain needs things from outside: the price list, the stock, the clock, a mail server. When the function reaches for them by itself, by reading a global or by calling the network, you cannot tell from its signature what it needs, and you cannot test it without the real thing.

The remedy is plain: the function takes what it needs as parameters. A dependency is a function value, and a struct collects the ones that belong together.

```cy
type Deps:
    -- Look a product up in the price list.
    price_of fn(str) -> ?Cents
    -- Are that many on the shelf?
    in_stock fn(str, int) -> bool

fn place(deps Deps, code str, qty int) -> OrderError!Cents:
    ...
```

The signature of `place` now tells three things: what it needs (`Deps`), how it can fail (`OrderError`) and what it gives (`Cents`). The body is a pure function of its inputs. The real program fills `Deps` with functions that read a file or ask a server. A test fills it with two lambdas, as the program on the right does.

> _Try it._ `place` asks for the price but never looks at the stock. Use `deps.in_stock` and fail with `.OutOfStock` when there is not enough. With the fake stock of 5 pieces, the second order is then rejected.

> _Background._ An effect system puts all three into one type, such as `Effect<Success, Error, Requirements>` in Effect for TypeScript, and the compiler checks that every requirement is provided before the program runs. Cyber has no effect system: the compiler tracks the errors in `E!T`, but it does not track what a function touches. Passing the dependencies as parameters gets the part that matters most in a script, a core that is pure and a thin shell that does the input and output. Wlaschin describes the same approach for F#: pass the dependencies as parameters.

```cy editor
type Cents(int)

type OrderError error:
    case UnknownProduct
    case OutOfStock

type Deps:
    price_of fn(str) -> ?Cents
    in_stock fn(str, int) -> bool

fn place(deps Deps, code str, qty int) -> OrderError!Cents:
    unit := deps.price_of(code) ?else return .UnknownProduct
    return Cents{unit.0 * qty}

-- A test: the dependencies are two small functions, with no file and no server.
fn test_price(code str) -> ?Cents:
    return switch code:
        case 'W1' => Cents{250}
        case 'G1' => Cents{1999}
        else => none

fake := Deps{
    price_of: test_price,
    in_stock: |code, qty| qty <= 5,
}

fn show(deps Deps, code str, qty int):
    total := place(deps, code, qty) !else |e|:
        print('%{qty} x %{code}: %{e}')
        return
    print('%{qty} x %{code}: %{total.0} cents')

show(fake, 'W1', 3)
show(fake, 'W1', 9)
show(fake, 'X9', 1)
```

```cy solution
type Cents(int)

type OrderError error:
    case UnknownProduct
    case OutOfStock

type Deps:
    price_of fn(str) -> ?Cents
    in_stock fn(str, int) -> bool

fn place(deps Deps, code str, qty int) -> OrderError!Cents:
    unit := deps.price_of(code) ?else return .UnknownProduct
    if !deps.in_stock(code, qty):
        return .OutOfStock
    return Cents{unit.0 * qty}

-- A test: the dependencies are two small functions, with no file and no server.
fn test_price(code str) -> ?Cents:
    return switch code:
        case 'W1' => Cents{250}
        case 'G1' => Cents{1999}
        else => none

fake := Deps{
    price_of: test_price,
    in_stock: |code, qty| qty <= 5,
}

fn show(deps Deps, code str, qty int):
    total := place(deps, code, qty) !else |e|:
        print('%{qty} x %{code}: %{e}')
        return
    print('%{qty} x %{code}: %{total.0} cents')

show(fake, 'W1', 3)
show(fake, 'W1', 9)
show(fake, 'X9', 1)
```

```expect
3 x W1: 750 cents
9 x W1: error.OutOfStock
1 x X9: error.UnknownProduct
```

# Memory

## Copies and references

Cyber has no garbage collector. Each value has one owner, and it is released when the owner goes out of scope. You rarely write anything for this, but it explains two rules that differ from Python.

A struct is a value. Assigning it copies it, as an earlier step showed. To share one value between several names, put it on the heap with `^`. The result is a reference `^T`. It is counted: the value is released when the last reference is gone.

```cy
type Counter:
    n int

a := ^Counter{n: 1}      -- a reference to a Counter on the heap
b := a                  -- the same Counter
b.n += 1
print(a.n)              --> 2
```

`a.*` is the whole value behind a reference. For a reference to a number, write `count.* += 1`.

A list `[]T` is in between. Assigning it shares the elements, so writing `b[0]` shows in `a`. But appending changes only the variable that it is done on. The next step shows how a function grows the list of its caller.

> _Try it._ `visit` gets a copy of the struct, so the caller's count stays 0. Change `stats` into a reference and the parameter into `^Stats`. The program then prints `3`.

> _Background._ Reference counting releases a value at a known place, at once, and runs its `@deinit`. A file closes when its last owner is gone, not at some later collection. The price is that a cycle of references is never released. Cyber does not collect cycles: values that are still alive when the program ends are part of a cycle, and the program reports them with a panic. Cyber 0.3 counted references for everything. Ownership and borrows came with 0.4, so that most values need no count at all.

```cy editor
type Stats:
    visits int

fn visit(s Stats):
    s.visits += 1

stats := Stats{visits: 0}
visit(stats)
visit(stats)
visit(stats)
print(stats.visits)
```

```cy solution
type Stats:
    visits int

fn visit(s ^Stats):
    s.visits += 1

stats := ^Stats{visits: 0}
visit(stats)
visit(stats)
visit(stats)
print(stats.visits)
```

```expect
3
```

## Borrows

A borrow lends a value to a function for the time of the call, without a copy and without the heap. `&x` borrows `x`, and the parameter type is `&T`. The function reaches the value with `.*`.

```cy
fn bump(n &int):
    n.* += 1

x := 1
bump(&x)
print(x)        --> 2
```

There are two kinds. A shared borrow `&T` can read the value and change plain data such as numbers. An exclusive borrow `&&T` is needed for a change that can move memory, such as appending to a list or replacing a string. While an exclusive borrow is alive, no other borrow of the value can be used.

A loop can borrow the elements, to change them in place:

```cy
for nums |&&n|:
    n.* *= 2
```

> _Try it._ `add_tag` should append to the list of the caller. Take the list as `&&[]str`, append with `tags.* += tag`, and pass `&&tags`. The program then prints `new,urgent`.

> _Background._ The compiler checks that a borrow never outlives the value and that an exclusive borrow is the only one in use. Rust ties every write to exclusivity. Cyber splits the line elsewhere: what matters is whether a change can invalidate another borrow, so a counter can be increased through a shared borrow while a loop reads the same struct. The check costs nothing at run time.

```cy editor
fn add_tag(tags []str, tag str):
    print('adding %{tag}')

tags := {'new'}
add_tag(tags, 'urgent')
print(tags.join(','))
```

```cy solution
fn add_tag(tags &&[]str, tag str):
    tags.* += tag

tags := {'new'}
add_tag(&&tags, 'urgent')
print(tags.join(','))
```

```expect
new,urgent
```

# Concurrency

## Generators

A `generator fn` produces a series of values, one at each `yield`. Calling it does not run the body: it returns a generator, and a `for` loop runs the body up to the next `yield` each time it asks for a value.

```cy
generator fn countdown(n int) -> int:
    for n..>0 |i|:
        yield i

for countdown(3) |v|:
    print(v)        -- 3, 2, 1
```

The values are computed as they are asked for, so a generator can describe a series without an end, and the loop decides when to stop.

> _Try it._ Make `fib` yield the Fibonacci numbers without an end: 1, 1, 2, 3, 5 and so on. The loop stops at the first one above 50, and the program prints the ten numbers up to 55.

> _Background._ Cyber 0.3 had one tool for everything concurrent, a fiber with its own stack. Now there are three, each for one job: a generator produces values, a fiber waits for something such as a network reply, and a thread (`spawn`) computes in parallel. A generator keeps a single frame, so it is cheap. Threads are not part of the WebAssembly build that runs this page. The manual covers them.

```cy editor
generator fn fib() -> int:
    yield 1
    yield 1

for fib() |v|:
    print(v)
    if v > 50:
        break
```

```cy solution
generator fn fib() -> int:
    a := 0
    b := 1
    while:
        yield b
        next := a + b
        a = b
        b = next

for fib() |v|:
    print(v)
    if v > 50:
        break
```

```expect
1
1
2
3
5
8
13
21
34
55
```

# Putting it together

## An order workflow

This last step puts the pieces together: records and newtypes for the data, an error set for the failures, a dependency as a parameter, and small functions joined with `!`.

An order passes through stages, and each stage has its own type. An `Unvalidated` order is what came in. A `Validated` order has been checked. A `Priced` order has a total. Each step of the workflow is a function from one stage to the next:

```cy
fn validate(o Unvalidated) -> OrderError!Validated
fn price(price_of fn(str) -> ?Cents, o Validated) -> OrderError!Priced
fn receipt(o Priced) -> str
```

The types fix the order of the steps. `price` takes a `Validated`, so an order that was not checked cannot be priced: the program does not compile. The whole workflow is these functions joined end to end, and everything that touches the outside world, here only `print`, stays in `run` at the edge.

> _Try it._ The program does not compile, because `place_order` skips a step. Read the error, then join the three steps in the right order. The program then accepts the first order and rejects the other three, each for its own reason.

> _Background._ Wlaschin models a workflow as a pipeline of functions between the states of a document, written down as types before any code: "unvalidated order", "validated order" and "priced order" are words that the people of the shop use. The design is then the list of signatures above, which a domain expert can read. Filling in the bodies is the smaller part of the work.

```cy editor fails
type Cents(int):
    with Ops[`+`]

type OrderError error:
    case NoCustomer
    case BadQuantity
    case UnknownProduct

type Line:
    code str
    qty  int

type Unvalidated:
    customer str
    lines    []Line

type Validated:
    customer str
    lines    []Line

type Priced:
    customer str
    total    Cents

fn validate(o Unvalidated) -> OrderError!Validated:
    if o.customer.trim().len() == 0:
        return .NoCustomer
    for o.lines |l|:
        if l.qty < 1:
            return .BadQuantity
    return Validated{customer: o.customer.trim(), lines: o.lines}

fn price(price_of fn(str) -> ?Cents, o Validated) -> OrderError!Priced:
    total := Cents{0}
    for o.lines |l|:
        unit := price_of(l.code) ?else return .UnknownProduct
        total = total + Cents{unit.0 * l.qty}
    return Priced{customer: o.customer, total: total}

fn receipt(o Priced) -> str:
    return '%{o.customer} pays %{o.total.0} cents'

fn place_order(price_of fn(str) -> ?Cents, o Unvalidated) -> OrderError!str:
    return receipt(price(price_of, o)!)

fn catalog(code str) -> ?Cents:
    return switch code:
        case 'W1' => Cents{250}
        case 'G1' => Cents{1999}
        else => none

fn run(customer str, lines []Line):
    msg := place_order(catalog, Unvalidated{customer: customer, lines: lines}) !else |e|:
        print('rejected: %{e}')
        return
    print(msg)

run('Ann', {Line{code: 'W1', qty: 2}, Line{code: 'G1', qty: 1}})
run('  ', {Line{code: 'W1', qty: 1}})
run('Bob', {Line{code: 'X9', qty: 1}})
run('Cy', {Line{code: 'W1', qty: 0}})
```

```cy solution
type Cents(int):
    with Ops[`+`]

type OrderError error:
    case NoCustomer
    case BadQuantity
    case UnknownProduct

type Line:
    code str
    qty  int

type Unvalidated:
    customer str
    lines    []Line

type Validated:
    customer str
    lines    []Line

type Priced:
    customer str
    total    Cents

fn validate(o Unvalidated) -> OrderError!Validated:
    if o.customer.trim().len() == 0:
        return .NoCustomer
    for o.lines |l|:
        if l.qty < 1:
            return .BadQuantity
    return Validated{customer: o.customer.trim(), lines: o.lines}

fn price(price_of fn(str) -> ?Cents, o Validated) -> OrderError!Priced:
    total := Cents{0}
    for o.lines |l|:
        unit := price_of(l.code) ?else return .UnknownProduct
        total = total + Cents{unit.0 * l.qty}
    return Priced{customer: o.customer, total: total}

fn receipt(o Priced) -> str:
    return '%{o.customer} pays %{o.total.0} cents'

fn place_order(price_of fn(str) -> ?Cents, o Unvalidated) -> OrderError!str:
    return receipt(price(price_of, validate(o)!)!)

fn catalog(code str) -> ?Cents:
    return switch code:
        case 'W1' => Cents{250}
        case 'G1' => Cents{1999}
        else => none

fn run(customer str, lines []Line):
    msg := place_order(catalog, Unvalidated{customer: customer, lines: lines}) !else |e|:
        print('rejected: %{e}')
        return
    print(msg)

run('Ann', {Line{code: 'W1', qty: 2}, Line{code: 'G1', qty: 1}})
run('  ', {Line{code: 'W1', qty: 1}})
run('Bob', {Line{code: 'X9', qty: 1}})
run('Cy', {Line{code: 'W1', qty: 0}})
```

```expect
Ann pays 2499 cents
rejected: error.NoCustomer
rejected: error.UnknownProduct
rejected: error.BadQuantity
```

## Where to go next

You have seen the core of the language. From here:

- The [playground](index.html) is an empty editor with more examples, completion and a Share button.
- The [manual](../docs.html) is the reference for everything in this tour and for what it left out: templates, compile-time evaluation, threads and fibers, modules, FFI and embedding.
- The [API reference](../api.html) lists the builtin and standard modules: `os`, `io`, `json`, `regex`, `time`, `http` and more.
- Install the `cyber` command from the [releases](https://github.com/soomtong/cyber/releases). `cyber doc <topic>` prints a section of the manual in the terminal, and `cyber check` and `cyber fmt` check and format your files.

The standard modules that do not need the operating system also run on this page. The program on the right uses two of them.

> _Try it._ Change the pattern or the data and run the program. There is nothing to solve here.

```cy editor
use json
use regex

-- Find every word that starts with a capital letter.
re := regex.compile('[A-Z][a-z]+')!
text := 'Ada wrote the first program. Grace found the first bug.'
names := []str{}
for re.find_all(text) |m|:
    names += m.text
print(names.join(', '))

-- Read JSON text into a struct.
type Lang:
    name str
    tags []str

lang := json.decode(Lang, '{"name": "Cyber", "tags": ["fast", "safe"]}')!
tags := lang.tags.join(' and ')
print('%{lang.name} is %{tags}')
```
