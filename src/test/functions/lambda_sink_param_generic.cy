use test

-- A lambda with a `sink` parameter in a template: as an argument, as a result, and declared in a generic body with the
-- template's types in its parameters (N-265, N-266).
type R:
    n int
global live int = 0
fn (&R) @deinit():
    live -= 1
fn mk(n int) -> R:
    live += 1
    return R{n: n}
fn apply[T Any](f fn(sink T) -> int, sink x T) -> int:
    return f(move x)
fn apply2(f fn(sink %T) -> int, sink x T) -> int:
    return f(move x)
fn mkf[T Any]() -> fn(sink T) -> int:
    return fn(sink x T) => 1
fn inner[T Any](sink x T) -> int:
    f := fn(sink y T) -> int:
        return 2
    g := fn(y T) -> int:
        return 3
    h := fn(k Func[fn(T) -> int], sink y T) -> int:
        return 5
    return f(move x)
fn inner2(sink x %T) -> int:
    f := fn(sink y T, k Func[fn(T) -> int], a Array[T], o ?T) -> int:
        return 2
    return f(move x, |z| 1, Array[T]{}, none)
type Box[T Any]:
    v T
fn (&Box[]) run(sink x T) -> int:
    f := fn(sink y T, b Array[T], k Func[fn(Box[T]) -> int]) => 7
    return f(move x, Array[T]{}, |z| 1)
fn run():
    test.eq(1, apply[R](fn(sink r R) => r.n, mk(1)))
    test.eq(3, apply[str](fn(sink s str) => s.len(), 'abc'))
    test.eq(1, apply[R](|r| r.n, mk(1)))
    test.eq(1, apply2(fn(sink r R) => r.n, mk(1)))
    test.eq(0, live)
    f := mkf[R]()
    test.eq(1, f(mk(1)))
    f2 := mkf[str]()
    test.eq(1, f2('a'.concat('b')))
    test.eq(2, inner[R](mk(1)))
    test.eq(2, inner[str]('abc'.concat('d')))
    test.eq(2, inner[^R](^mk(2)))
    test.eq(2, inner2(mk(1)))
    test.eq(2, inner2('abc'.concat('d')))
    test.eq(2, inner2(^mk(2)))
    test.eq(0, live)
    b := Box[R]{v: mk(1)}
    test.eq(7, b.run(mk(2)))
    b2 := Box[str]{v: 'a'}
    test.eq(7, b2.run('q'.concat('a')))
run()
test.eq(0, live)
--cytest: pass
