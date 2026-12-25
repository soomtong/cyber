use test

-- A `scope` method of a temporary value at compile time: the borrow it returns stays valid to the end of the
-- statement, as at run time.
type P:
    x int
    s str

fn (scope &P) me() -> scope &P:
    return self

fn (&P) get() -> int:
    return self.x

fn (scope &P) `+`(n int) -> scope &P:
    return self

type W:
    p P

fn (scope &W) @index(i int) -> scope &P:
    return self.p.me()

fn mk(x int) -> P:
    return P{x: x, s: 'abcdefghijklmnopqrstuvwxyz' + str(x)}

fn take(p &P) -> int:
    return p.x

fn field() -> int:
    return P{x: 5, s: 'abc'}.me().me().x

fn arg() -> int:
    return take(P{x: 6, s: 'abc'}.me())

fn method() -> int:
    return P{x: 7, s: 'abc'}.me().get()

fn deref() -> int:
    return P{x: 8, s: 'abc'}.me().*.x

fn copy() -> int:
    v := P{x: 9, s: 'abc'}.me().*
    return v.x

fn loop() -> int:
    t := 0
    for 0..4 |i|:
        t += P{x: i, s: 'abc'}.me().x
    return t

fn text() -> str:
    return mk(1).me().s

fn op() -> int:
    return (mk(11) + 1).x

fn index() -> str:
    return W{p: mk(12)}[0].s

const A = field()
const B = arg()
const C = method()
const D = deref()
const E = copy()
const F = loop()
const G = P{x: 10, s: 'abc'}.me().x
test.eq({A, B, C, D, E, F, G}, {5, 6, 7, 8, 9, 6, 10})
test.eq({field(), arg(), method(), deref(), copy(), loop()}, {5, 6, 7, 8, 9, 6})

const T = text()
const O = op()
const I = index()
test.eq(T, 'abcdefghijklmnopqrstuvwxyz1')
test.eq(O, 11)
test.eq(I, 'abcdefghijklmnopqrstuvwxyz12')
test.eq({text(), index()}, {T, I})
test.eq(op(), 11)

--cytest: pass
