-- A type alias with type parameters can be declared under a type, like one without (N-197).
use test

type P:
    a int
type P::Two[K Any] = [2]K
type P::One = int

fn (&P) pair() -> P.Two[int]:
    return {self.a, self.a + 1}

fn P::mk(k int) -> P.Two[int]:
    return {k, k}

-- `Self` is the type, as in an alias without parameters.
type P::Me[K Any] = Self

-- A parent that is a template type.
type G[T Any]:
    v T
type G::Arr[K Any] = [2]K
fn (&G[]) two() -> G.Arr[T]:
    return {self.v, self.v}

-- Parameters are inferred through the alias.
type P::Pair[K Any] = [2]K
fn first(x P.Pair[%T]) -> T:
    return x[0]

type E enum:
    case x
type E::Of[T Any] = ?T

-- A template alias of the same name at the top level is another symbol.
type Two[K Any] = [3]K

fn main():
    x := P.Two[int]{1, 2}
    test.eq(2, x[1])
    test.eq(2, x.len())
    p := P{a: 5}
    test.eq(6, p.pair()[1])
    y := P.Two[str]{'a', 'b'}
    test.eq('b', y[1])
    test.eq(4, P.mk(4)[0])
    o := E.Of[int](3)
    test.eq(3, o.?)
    var w P.One = 3
    test.eq(3, w)
    test.eq(3, Two[int]{1, 2, 3}.len())
    var me P.Me[int] = P{a: 1}
    test.eq(1, me.a)
    g := G[int]{v: 3}
    test.eq(3, g.two()[1])
    test.eq(7, first(P.Pair[int]{7, 8}))

--cytest: pass
