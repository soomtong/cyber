use test

-- A type that a lambda parameter names first is resolved: a `Func` parameter of a lambda called with a lambda
-- panicked the compiler with 'Expected resolved type Func.' (a leak of the `Func` in a release build), and a field
-- of such a type was not found (N-266).
type Wrap[T Any]:
    x T
fn run():
    h := fn(k Func[fn(int) -> int]) -> int:
        return k(1)
    base := 10
    test.eq(11, h(|n| n + base))
    test.eq(2, h(|n| n + 1))
    g := fn(a, b Func[fn(int) -> int]) -> int:
        return a(1) + b(2)
    test.eq(3, g(|n| n, |n| n))
    w := fn(k Wrap[int]) => k.x
    test.eq(9, w(Wrap[int]{x: 9}))
run()

--cytest: pass
