use test
use meta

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
test.eq(2010, foo(pair(Box[float]{v: 1.0}, Box[int]{v: 1})) - 1)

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

-- A template overload among the candidates, and a pick that needs a conversion (`int` to `?int`): the pick and the
-- pass that matched it are kept.
fn opt(a ?int) -> int:
    return a.? + 1
fn opt(a ?float) -> int:
    return 0
fn opt(a []%T) -> int:
    return 0
test.eq(31, opt(opt(opt(opt(opt(opt(opt(opt(opt(opt(opt(opt(opt(opt(opt(opt(opt(opt(opt(opt(opt(opt(opt(opt(opt(opt(opt(opt(opt(opt(1)))))))))))))))))))))))))))))))

-- A call in a lambda that is an argument of an overloaded call: the lambda is created again for each candidate of
-- the parent, and the nested call keeps its pick for the same lambda node and signature.
fn app(f fn(str) -> str) -> int:
    return 0
fn app(f fn(float) -> float) -> int:
    return 0
fn app(f fn(int) -> int) -> int:
    return f(1)
test.eq(13, app(fn(x int) -> int => foo(app(fn(x int) -> int => foo(app(fn(x int) -> int => foo(app(fn(x int) -> int => foo(app(fn(x int) -> int => foo(app(fn(x int) -> int => foo(app(fn(x int) -> int => foo(app(fn(x int) -> int => foo(app(fn(x int) -> int => foo(app(fn(x int) -> int => foo(app(fn(x int) -> int => foo(app(fn(x int) -> int => foo(1)))))))))))))))))))))))))

-- An inferred lambda that infers its result type gets other parameter types for each candidate of the parent: a call
-- in it picks again for each.
fn pk(a ?int) -> int:
    return 1
fn pk(a int) -> int:
    return 2
fn m(f fn(?int) -> %U, x str) -> U:
    return f(5)
fn m(f fn(int) -> %U, x int) -> U:
    return f(5)
test.eq(2, m(|a| pk(a), 1))
test.eq(1, m(|a| pk(a), 'x'))

-- A `#for` of cases in a `switch` analyzes the case again with another capture type: a call in it picks again.
type Ch enum:
    case a ?int
    case b int

fn run(x str, f fn(Ch) -> int) -> int:
    return 0
fn run(x int, f fn(Ch) -> int) -> int:
    return f(Ch.a(5)) * 10 + f(Ch.b(5))

test.eq(12, run(1, fn(v Ch) -> int:
    switch meta.choice_tag(v):
        #for meta.enum_values(Ch.Tag) |Tag|:
            case Tag:
                return pk(meta.access_choice_case(v, Tag))
    return 0
))

--cytest: pass
