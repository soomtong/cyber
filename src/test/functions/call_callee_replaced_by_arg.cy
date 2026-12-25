use test

-- A counted callee, a `^Dyn[T]` receiver or a function value (`Func`), is read before the arguments. An argument
-- that replaces it does not free it while the call uses it: the call runs the old one, which is freed after. So
-- does a called function that replaces a global callee.

global log str = ''

type Shape trait:
    fn grow(n int) -> int
    fn area() -> int

type Square:
    with Shape
    side int
    name str

fn (&Square) grow(n int) -> int:
    log += self.name + ' '
    return self.side + n

fn (&Square) area() -> int:
    log += self.name + ' '
    return self.side

fn (&Square) @deinit():
    -- The last values of `G` and `GH.s` are freed at the end of the program, after `log`.
    if self.side != 80:
        log += '~' + self.name + ' '

fn mk(n int) -> ^Dyn[Shape]:
    return ^Square{side: n, name: 'sq%{n}'}

type H:
    s ^Dyn[Shape]

fn replace(h ^H) -> int:
    h.s = mk(50)
    return 5

fn replace2(h &&H) -> int:
    h.s = mk(60)
    return 6

fn set(s &&^Dyn[Shape]) -> int:
    s.* = mk(70)
    return 7

global G ^Dyn[Shape] = mk(2)

fn setg() -> int:
    G = mk(80)
    return 8

type Fn1 = fn(int) -> int

type F:
    f Func[Fn1]

fn rf(h ^F) -> int:
    h.f = |n| n + 100
    return 5

fn set_f(f &&Func[Fn1]) -> int:
    f.* = |n| n + 200
    return 6

-- Replaces the global it is called through.
type Grower:
    with Shape
    name str

fn (&Grower) grow(n int) -> int:
    return n

fn (&Grower) area() -> int:
    G = mk(80)
    log += self.name + ' '
    return 1

fn (&Grower) @deinit():
    log += '~' + self.name + ' '

type W:
    p &&^Dyn[Shape]

fn (&&W) repl() -> int:
    self.p.* = mk(33)
    return 3

global GH ^H = ^H{s: mk(30)}

fn rg() -> int:
    GH.s = mk(80)
    return 5

fn field_ref() -> int:
    h := ^H{s: mk(1)}
    return h.s.grow(replace(h))

fn field_local() -> int:
    h := H{s: mk(3)}
    return h.s.grow(replace2(&&h))

fn local() -> int:
    s := mk(4)
    return s.grow(set(&&s))

-- The argument does not read `h` itself but an alias of it.
fn field_ref_alias() -> int:
    h := ^H{s: mk(1)}
    h2 := h
    return h.s.grow(replace(h2))

-- A `^H` parameter that the argument changes through a global.
fn field_param(h ^H) -> int:
    return h.s.grow(rg())

-- A borrow made before the call.
fn local_borrowed() -> int:
    s := mk(4)
    b := &&s
    return s.grow(set(b))

fn local_borrowed_in_struct() -> int:
    s := mk(4)
    w := W{p: &&s}
    return s.grow(w.repl())

fn func_borrowed() -> int:
    var f Func[Fn1] = |n| n + 1
    b := &&f
    return f(set_f(b))

test.eq(6, field_ref())
test.eq('sq1 ~sq1 ~sq50 ', log)
log = ''
test.eq(9, field_local())
test.eq('sq3 ~sq3 ~sq60 ', log)
log = ''
test.eq(11, local())
test.eq('sq4 ~sq4 ~sq70 ', log)
log = ''
test.eq(10, G.grow(setg()))
test.eq('sq2 ~sq2 ', log)
log = ''
test.eq(6, field_ref_alias())
test.eq('sq1 ~sq1 ~sq50 ', log)
log = ''
test.eq(35, field_param(GH))
test.eq('sq30 ~sq30 ', log)
log = ''
test.eq(11, local_borrowed())
test.eq('sq4 ~sq4 ~sq70 ', log)
log = ''
test.eq(7, local_borrowed_in_struct())
test.eq('sq4 ~sq4 ~sq33 ', log)
log = ''
G = ^Grower{name: 'gr'}
test.eq(1, G.area())
test.eq('gr ~gr ', log)
log = ''

tag := 'tag'
h := ^F{f: |n| n + tag.len()}
test.eq(8, h.f(rf(h)))
test.eq(105, h.f(5))
var f Func[Fn1] = |n| n + tag.len() + 1
test.eq(10, f(set_f(&&f)))
test.eq(205, f(5))
test.eq(7, func_borrowed())

--cytest: pass
