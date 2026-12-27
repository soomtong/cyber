use meta
use test

-- `meta.consume` skips the `@deinit` of the local, and still releases its members. A leak fails the test.
global log str = ''

type In:
    id int
fn (&&In) @deinit():
    log += 'in%{self.id} '

type Res:
    s  str
    xs []int
    in In
    n  int
fn (&&Res) @deinit():
    log += 'res%{self.n} '

fn mk(n int) -> Res:
    return {s: 'a' + str(n), xs: {n, n}, in: In{id: n}, n: n}

fn (sink Res) take() -> str:
    s := self.s
    meta.consume(self)
    log += 'end '
    return s
test.eq(mk(1).take(), 'a1')
test.eq(log, 'in1 end ')
log = ''

-- From one branch: the other one deinitializes the value.
fn (sink Res) maybe(keep bool) -> int:
    n := self.n
    if keep:
        meta.consume(self)
    else:
        n = -n
    return n
test.eq(mk(2).maybe(true), 2)
test.eq(log, 'in2 ')
log = ''
test.eq(mk(3).maybe(false), -3)
test.eq(log, 'res3 in3 ')
log = ''

-- A local, and one of each round of a loop.
fn rounds() -> int:
    sum := 0
    for 0..3 |i|:
        r := mk(i)
        sum += r.n
        meta.consume(r)
    return sum
test.eq(rounds(), 3)
test.eq(log, 'in0 in1 in2 ')
log = ''

-- A type without a `@deinit` is deinitialized as usual.
type Plain:
    s  str
    in In
fn plain() -> str:
    p := Plain{s: 'p' + str(1), in: In{id: 7}}
    s := p.s
    meta.consume(p)
    r := ^In{id: 8}
    meta.consume(r)
    t := 't' + str(2)
    meta.consume(t)
    var o ?str = 'o' + str(3)
    meta.consume(o)
    return s
test.eq(plain(), 'p1')
test.eq(log, 'in7 in8 ')
log = ''

-- A parameter that the caller lends stays with the caller.
fn lent(s str) -> int:
    n := s.len()
    meta.consume(s)
    return n
word := 'w' + str(4)
test.eq(lent(word), 2)
test.eq(word, 'w4')

-- A member with raw memory: the owner of the buffer releases it by hand.
type Buf[T Any]:
    ptr  Ptr[T]
    name str
fn (&&Buf[]) @deinit():
    free(self.ptr)
fn (sink Buf[]) into_ptr() -> Ptr[T]:
    p := self.ptr
    meta.consume(self)
    return p
b := Buf[int]{ptr: alloc(int, 1).ptr, name: 'b' + str(5)}
p := b.into_ptr()
p[0] = 9
test.eq(p[0], 9)
free(p)

-- A choice with a `@deinit`.
type C enum:
    case a str
    case b int
fn (&&C) @deinit():
    log += 'c '
fn choice(keep bool):
    c := C.a('x' + str(1))
    if keep:
        meta.consume(c)
choice(true)
test.eq(log, '')
choice(false)
test.eq(log, 'c ')
log = ''

-- A fiber that is cancelled in the `@deinit` of a member does not destruct the local again.
global stopping bool = false
type Stop:
    s str
fn (&&Stop) @deinit():
    log += 'stop '
    if stopping:
        suspend
type Outer:
    a In
    b Stop
fn (&&Outer) @deinit():
    log += 'outer '
fn stops():
    o := Outer{a: In{id: 1}, b: Stop{s: 's' + str(1)}}
    meta.consume(o)
    log += 'never '
fb := fiber stops()
stopping = true
test.eq(fb.resume(), .suspended)
stopping = false
test.eq(fb.cancel(), true)
test.eq(log, 'in1 stop ')

--cytest: pass
