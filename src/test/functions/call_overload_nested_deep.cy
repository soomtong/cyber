use test

fn foo(a int) -> int:
    return a + 1
fn foo(a float) -> float:
    return a
fn foo(a str) -> str:
    return a

fn bar(a str) -> str:
    return a
fn bar(a float) -> int:
    return 10
fn bar(a int) -> float:
    return 0.5

-- A parent overloaded call analyzes its arguments again for each candidate. A nested call tries only the overload
-- it picked before, so the matching does not grow with the power of the depth (findings N-31): 40 levels took
-- hours.
test.eq(41, foo(foo(foo(foo(foo(foo(foo(foo(foo(foo(foo(foo(foo(foo(foo(foo(foo(foo(foo(foo(foo(foo(foo(foo(foo(foo(foo(foo(foo(foo(foo(foo(foo(foo(foo(foo(foo(foo(foo(foo(1)))))))))))))))))))))))))))))))))))))))))

-- Each nested call keeps its own pick: `bar(1.5)` is 10, `foo(10)` is 11, `bar(11)` is 0.5, `foo(0.5)` is 0.5,
-- `bar(0.5)` is 10.
test.eq(10, bar(foo(bar(foo(bar(1.5))))))
test.eq('ab', foo(bar(foo('ab'))))

-- The default of a field of a template type is the same node for each instance, with other types. A call in it
-- picks again under each instance: `Box[int]` takes `foo(int)`, though `foo(float)` would fit by conversion.
fn foo2(a int) -> int:
    return 1
fn foo2(a float) -> float:
    return 2.0
fn g(a int) -> int:
    return 10
fn g(a float) -> int:
    return 20
type Box[T Any]:
    v T
    k int = g(foo2(T(0)))
fn pair(a Box[float], b Box[int]) -> int:
    return a.k * 100 + b.k
test.eq(2010, foo(pair(Box[float]{v=1.0}, Box[int]{v=1})) - 1)

-- The same under an exact match that a picked conversion would hide: `Box2[int]` takes `foo3(int)`, not `foo3(?int)`.
fn foo3(a ?int) -> int:
    return 1
fn foo3(a int) -> int:
    return 2
fn sum(a int, b int) -> int:
    return a * 10 + b
fn sum(a str, b str) -> int:
    return 0
type Box2[T Any]:
    v int = foo3(T(3))
test.eq(12, sum(Box2[?int]{}.v, Box2[int]{}.v))

--cytest: pass
