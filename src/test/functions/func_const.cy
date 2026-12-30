use test
use lib '../modules/test_mods/func_const.cy'
use { Triple } from '../modules/test_mods/func_const.cy'

-- A constant can name a function (N-294).
fn double(a int) -> int:
    return a * 2
fn ident[T Any](a T) -> T:
    return a
fn pick(a int) -> int:
    return a
fn pick(a str) -> str:
    return a

const Double = double
const Ident = ident[int]
const Again = Double
const Typed fn(int) -> int = double
-- The type picks the overload.
const Pick fn(str) -> str = pick
-- Declared before the function.
const Early = later
fn later() -> str:
    return 'later'

test.eq(2, Double(1))
test.eq(5, Ident(5))
test.eq(4, Again(2))
test.eq(6, Typed(3))
test.eq('a', Pick('a'))
test.eq('later', Early())

-- As a value: it is the function.
f := Double
test.eq(8, f(4))
test.assert(f == double)
fs := []fn(int) -> int{Double, Ident}
test.eq(7, fs[1](7))
fn apply(g fn(int) -> int, n int) -> int:
    return g(n)
fn apply_const(const g fn(int) -> int, n int) -> int:
    return g(n)
fn apply_func(g Func[fn(int) -> int], n int) -> int:
    return g(n)
test.eq(10, apply(Double, 5))
test.eq(12, apply_const(Double, 6))
test.eq(14, apply_func(Double, 7))

-- At compile time.
const Sixteen = Double(8)
test.eq(16, Sixteen)
sized := [Double(1)]int{1, 2}
test.eq(2, sized.len())

-- In a function body and in a global.
fn body() -> int:
    const Local = double
    return Local(9)
test.eq(18, body())
global G int = Double(10)
test.eq(20, G)

-- A function and a method of a type.
type P:
    x int
fn P::new(x int) -> P:
    return {x: x}
fn (&P) get() -> int:
    return self.x
const New = P.new
const Get = P.get
p := New(3)
test.eq(3, Get(&p))

-- Of a module.
test.eq(3, lib.Triple(1))
test.eq(6, Triple(2))
const Nine = lib.Triple(3)
test.eq(9, Nine)
--cytest: pass
