use test

-- An argument that is not a value for a template parameter (`%T type`, `%N int`) goes on to the next overload.
fn g(%T type, x T) -> int:
    return 1
fn g(a str, b ?int) -> int:
    return 2
test.eq(1, g(int, 3))
test.eq(2, g('ab', 3))

fn n(%N int, x int) -> int:
    return N
fn n(a str, x ?int) -> int:
    return 100
test.eq(3, n(3, 4))
test.eq(100, n('ab', 4))

-- Both overloads have a template parameter, in either order.
fn k(%N int, x int) -> int:
    return N
fn k(%T type, x T) -> int:
    return 200
test.eq(5, k(5, 1))
test.eq(200, k(int, 1))

fn k2(%T type, x T) -> int:
    return 200
fn k2(%N int, x int) -> int:
    return N
test.eq(5, k2(5, 1))
test.eq(200, k2(int, 1))

-- The template parameter after an argument that is already evaluated.
fn last(s str, %T type) -> str:
    return s + '!'
fn last(s str, b ?int) -> str:
    return s + '?'
test.eq('ab!', last('a' + 'b', int))
test.eq('ab?', last('a' + 'b', 3))

-- A method, and a constant as the argument.
type P:
    a int
fn (&P) add(%N int, x int) -> int:
    return self.a + N + x
fn (&P) add(s str, x ?int) -> int:
    return self.a + s.len()
const S = 'abc'
p := P{a: 10}
test.eq(17, p.add(3, 4))
test.eq(12, p.add('ab', 4))
test.eq(13, p.add(S, 4))

-- A call at compile time picks the same overloads.
const A = g(int, 3)
const B = g('ab', 3)
const C = n(3, 4)
const D = n('ab', 4)
test.eq(1, A)
test.eq(2, B)
test.eq(3, C)
test.eq(100, D)

-- An argument that was evaluated before the template parameter is moved, dropped or captured once. `?str` makes the
-- template overload the first one that is tried.
type R:
    n int
global drops int = 0
fn (&&R) @deinit():
    drops += 1
fn take(r R, %T type) -> int:
    return 1
fn take(r R, s ?str) -> int:
    return r.n + (s ?else '').len()
fn take_local() -> int:
    r := R{n: 4}
    return take(move r, 'abc')
test.eq(7, take_local())
test.eq(1, drops)
test.eq(8, take(R{n: 5}, 'abc'))
test.eq(2, drops)

fn cap(f Func[fn(int) -> int], %N int) -> int:
    return N
fn cap(f Func[fn(int) -> int], s ?str) -> int:
    return f(1) + (s ?else '').len()
fn call_cap() -> int:
    k := []int{1, 2}
    return cap(|x| k.len() + x, 'abc') * 10 + cap(|x| k.len(), 4)
test.eq(64, call_cap())

-- An argument that is known only at run time goes on to the next overload too: a local, a lambda, a literal of a
-- struct (N-186).
fn rt(%T type, x T) -> int:
    return 1
fn rt(a str, b ?int) -> int:
    return 2
fn rt(f Func[fn(int) -> int], b ?int) -> int:
    return f(b ?else 0)
fn rt(r R, b ?int) -> int:
    return r.n
fn call_rt() -> int:
    s := 'ab'
    k := 5
    return rt(s, 3) * 1000 + rt(|x| x + k, 3) + rt(R{n: 100}, 3) + rt(int, 3) * 10000
test.eq(12108, call_rt())

-- An initializer that a type cannot be made from.
fn lit(%T type, x int) -> int:
    return 1
fn lit(r R, b ?int) -> int:
    return r.n
test.eq(7, lit({n: 7}, 3))

-- A template passes its type parameter on to an overloaded call (N-188).
fn tp(%T type, x int) -> str:
    return 'type'
fn tp(a str, b ?int) -> str:
    return a
fn wrap(%T type) -> str:
    return tp(T, 1)
test.eq('type', wrap(int))

-- The value overload is declared first (N-292).
fn fv(n int, v float) -> int:
    return 1
fn fv(%T type, n int) -> int:
    return 2
fn gv(%T type) -> int:
    return fv(T, 3)
test.eq(2, gv(int))

--cytest: pass
