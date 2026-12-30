use t 'test'

-- A lambda with a block binds the result type of a function type from its `return` values.
fn run(op &OpaqueFunc[fn() -> %T]) -> T:
    return op()

fn try_run(op &OpaqueFunc[fn() -> !%T]) -> !T:
    return op()

fn map(items []%T, f fn(T) -> %U) -> []U:
    out := []U{}
    for items |it|:
        out += f(it)
    return out

type Bad error:
    case Flaky

fn flaky(n int) -> Bad!int:
    if n < 2:
        return error.Flaky
    return n * 10

-- The type of the first value.
a := run(|_|):
    x := 2
    return x * 10
t.eq(a, 20)

-- With a parameter.
names := map([]int{1, 2, 3}, |x|):
    if x == 2:
        return 'two'
    return 'n%{x}'
t.eq(names, {'n1', 'two', 'n3'})

-- `return error.X` makes it `!U`.
tries := ^0
b := try_run(|_|):
    tries.* += 1
    if tries.* < 2:
        return error.Flaky
    return 'ok'
t.eq(b !else 'failed', 'failed')
c := run(|_|):
    if tries.* > 100:
        return error.Flaky
    return 5
t.eq(c !else -1, 5)

-- A `!` that leaves the lambda makes it `!U`.
d := run(|_|):
    v := flaky(3)!
    return v + 1
t.eq(d!, 31)
e := run(|_|):
    return flaky(1)!
t.eq(e !else -1, -1)

-- A `!T` value after a `T` value makes it `!T`.
f := run(|_|):
    if tries.* > 100:
        return 1
    return flaky(5)
t.eq(f!, 50)

-- Without a value, `void`. A name takes it only with the type written out (N-295).
log := ^ArrayStore[str]{}
var g void = run(|_|):
    log << 'ran'
t.eq(type.name(type.of(g)), 'void')
t.eq(log.len(), 1)

-- Nested lambdas.
h := run(|_|):
    inner := run(|_|):
        return 'in'
    return inner + 'out'
t.eq(h, 'inout')

-- `return none` with a value makes it `?U`.
o := map([]int{1, 5}, |x|):
    if x > 3:
        return none
    return x
t.eq(o, {1, none})

-- A `never` value does not set the type.
p := map([]int{3}, |x|):
    if x > 5:
        return panic('too big')
    return x * 2
t.eq(p, {6})

-- Among overloads, a body that does not fit the result type that its first value gave goes on to the next one.
fn conv(x %T, f fn(T) -> %U) -> str:
    return 'generic'
fn conv(x %T, f fn(T) -> ?T) -> str:
    return 'option'
fn conv2(x %T, f fn(T) -> %U) -> str:
    return 'generic'
fn conv2(x %T, f fn(T) -> float) -> str:
    return 'float'
c1 := conv(1, |x|):
    return none
t.eq(c1, 'option')
c2 := conv2(1, |x|):
    if x > 3:
        return 1
    return 2.5
t.eq(c2, 'float')
c3 := conv2(1, |x|):
    return x + 1
t.eq(c3, 'generic')

-- A parameter that declares `!%U` or `?%U` makes a lambda that returns a plain value a `!U` or a `?U`.
fn opt_run(op &OpaqueFunc[fn() -> ?%T]) -> ?T:
    return op()
fn fmap(x %T, f fn(T) -> !%U) -> !U:
    return f(x)
t.eq(try_run(|_| 6)!, 6)
t.eq(opt_run(|_| 5).?, 5)
t.eq(fmap(2, |x| x * 3)!, 6)
q := try_run(|_|):
    return 'plain'
t.eq(q!, 'plain')
r := opt_run(|_|):
    return 7
t.eq(r.?, 7)
-- `error` alone is `!void`, for an expression lambda like for a block.
e1 := try_run(|_| error.Flaky)
try:
    e1!
    t.fail()
else |err|:
    t.eq(err, error.Flaky)

--cytest: pass
