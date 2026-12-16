use test

-- A counted callee, a `^Dyn[T]` receiver or a function value (`Func`), is read before the arguments. An argument
-- that replaces it does not free it while the call uses it: the call runs the old one, which is freed after.

global log str = ''

type Shape trait:
    fn grow(n int) -> int

type Square:
    with Shape
    side int
    name str

fn (&Square) grow(n int) -> int:
    log += self.name + ' '
    return self.side + n

fn (&Square) @deinit():
    -- The last value of `G` is freed at the end of the program, after `log`.
    if self.side != 80:
        log += '~' + self.name + ' '

fn mk(n int) -> ^Dyn[Shape]:
    return ^Square{side=n, name='sq%{n}'}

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

fn field_ref() -> int:
    h := ^H{s=mk(1)}
    return h.s.grow(replace(h))

fn field_local() -> int:
    h := H{s=mk(3)}
    return h.s.grow(replace2(&&h))

fn local() -> int:
    s := mk(4)
    return s.grow(set(&&s))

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

tag := 'tag'
h := ^F{f=|n| n + tag.len()}
test.eq(8, h.f(rf(h)))
test.eq(105, h.f(5))
var f Func[Fn1] = |n| n + tag.len() + 1
test.eq(10, f(set_f(&&f)))
test.eq(205, f(5))

--cytest: pass
