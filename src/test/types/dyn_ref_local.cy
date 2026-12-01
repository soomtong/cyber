use test

-- A local `^T` converted to `^Dyn[Trait]` keeps its own count: both stay alive and the value is freed once (F-249).
type T trait:
    fn f() -> int

type R:
    with T
    n int

global freed int = 0

fn (&R) @deinit():
    freed += 1

fn (&R) f() -> int:
    return self.n

fn take(d ^Dyn[T]) -> int:
    return d.f()

fn mk(r ^R) -> ^Dyn[T]:
    return r

fn go():
    r := ^R{n = 1}
    var d ^Dyn[T] = r
    test.eq(d.f(), 1)
    test.eq(r.n, 1)
    test.eq(take(r), 1)
    test.eq(take(^R{n = 2}), 2)
    d2 := mk(r)
    test.eq(d2.f(), 1)
    r2 := ^R{n = 3}
    var e ^Dyn[T] = move r2
    test.eq(e.f(), 3)
    var xs []^Dyn[T] = {r, ^R{n = 4}}
    test.eq(xs.len(), 2)
    test.eq(xs[0].f(), 1)
go()
test.eq(freed, 4)

--cytest: pass
