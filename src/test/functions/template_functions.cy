use test

-- Inferred template param type.
fn add(a %T, b T) -> T:
    return a + b
test.eq(add(1, 2), 3)
test.eq(add(1.0, 2.0), 3.0)

-- Inferred template param.
fn add2(%T type, a T, b T) -> T:
    return a + b
test.eq(add2(int, 1, 2), 3)
test.eq(add2(float, 1.0, 2.0), 3.0)

-- Explicit template param.
fn add3[T Any](i int, a T, b T) -> T:
    return i + a + b
test.eq(add3[int](1, 2, 3), 6)

-- All compile-time parameters still generates different runtime functions.
fn foo[T Any]() -> int:
    return 123
-- An infer parameter inside an exclusive borrow.
fn push_twice(xs &&[]%T, v T):
    xs.append(v)
    xs.append(v)
nums := []int{1}
push_twice(&&nums, 5)
test.eq(3, nums.len())
test.eq(5, nums[2])
words := []str{}
push_twice(&&words, 'a')
test.eq('a', words[1])

-- An expanded function template is called at compile time (N-293).
fn ident[T Any](a T) -> T:
    return a
fn through[T Any](a T) -> T:
    return ident[T](a)
fn fact[T Any](n T) -> T:
    if n <= 1: return 1
    return n * fact[T](n - 1)
fn plus_n[T Any, const N int](a T) -> T:
    return a + N
const Three = ident[int](1) + ident[int](2)
const Name = through[str]('ab')
const Fact5 = fact[int](5)
const Five = plus_n[int, 4](1)
test.eq(3, Three)
test.eq('ab', Name)
test.eq(120, Fact5)
test.eq(5, Five)
-- In a function that runs at compile time, with a borrow, and with a struct.
fn doubled(n int) -> int:
    return ident[int](n) * 2
fn read[T Any](a &T) -> T:
    return a.*
type Named:
    name str
    n int
fn second[T Any](a T, b T) -> T:
    return b
const Doubled = doubled(4)
const Read = read[str](&Name)
const Second = second[Named](Named{name: 'a', n: 1}, Named{name: 'b' + 'c', n: 2})
test.eq(8, Doubled)
test.eq('ab', Read)
test.eq('bc', Second.name)
test.eq(2, Second.n)
const Grouped = (ident[int])(6)
test.eq(6, Grouped)
sized := [ident[int](3)]int{1, 2, 3}
test.eq(3, sized.len())

test.eq(foo[int], foo[int])
test.assert(foo[int] != foo[float])

--cytest: pass