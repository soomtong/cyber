use test

-- A call that returns a borrow runs at its turn among the arguments, also when the call adds a statement before
-- itself (a borrow mark) that evaluates the later arguments into hidden locals (N-223).
global Log str = ''
fn note(s str) -> str:
    Log = Log + s
    return s

type It:
    s str
fn (&&It) join(b &It, n int):
    self.s = b.s.concat('%{n}')
fn first(scope o &It) -> scope &It:
    _ = note('f')
    return o
fn second() -> int:
    _ = note('s')
    return 2

xs := []It{It{s: 'a'}, It{s: 'b'}}
other := It{s: 'c'}
xs[1].join(first(&other), second())
test.eq('fs', Log)
test.eq('c2', xs[1].s)

-- With a `void` argument and values after it (N-81).
fn noteV(s str) -> void:
    _ = note(s)
fn link(a &It, v void, b str, n int) -> str:
    return a.s + b + '%{n}'
fn noteI(s str, n int) -> int:
    _ = note(s)
    return n
Log = ''
test.eq('cb-padding-padding-padding1', link(first(&other), noteV('a'), note('b') + '-padding-padding-padding', noteI('c', 1)))
test.eq('fabc', Log)

-- A later argument with an early exit.
fn maybe(ok bool) -> ?int:
    _ = note('m')
    return if (ok) 5 else none
fn take2(a &It, n int) -> str:
    return a.s + '%{n}'
fn early(ok bool) -> str:
    o := It{s: 'c'}
    return take2(first(&o), maybe(ok) ?else 0)
Log = ''
test.eq('c5', early(true))
test.eq('fm', Log)
Log = ''
test.eq('c0', early(false))
test.eq('fm', Log)

-- The argument of an in-place call that replaces the receiver's reference: the value goes to the new object (N-136).
type N:
    xs []int = {}
fn mk() -> ^N:
    return ^N{}
global R ^N = mk()
fn viewx(scope b &[]int) -> scope [&]int:
    R = mk()
    return b.span()
loc := []int{1, 2, 3}
R.xs.append(viewx(&loc))
test.eq(3, R.xs.len())

-- A fiber canceled in the borrow call or in a later argument leaks nothing.
fn nearS(scope o &It) -> scope &It:
    suspend
    return o
fn suspI() -> int:
    suspend
    return 1
fn f5():
    o := It{s: 'x-long-padding-padding-padding-padding'}
    _ = take2(nearS(&o), suspI())
fb1 := fiber f5()
_ = fb1.resume()
_ = fb1.cancel()
fb2 := fiber f5()
_ = fb2.resume()
_ = fb2.resume()
_ = fb2.cancel()
fb3 := fiber f5()
_ = fb3.resume()
_ = fb3.resume()
_ = fb3.resume()

--cytest: pass
