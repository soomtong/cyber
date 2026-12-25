use t 'test'

-- `E!%T` infers `T` inside a type argument or an element type, like `Box[%T]`.
type A error:
    case X

type B error:
    case Y

type Box[T Any]:
    v T

fn un(b Box[A!%T]) -> T:
    return b.v !else panic('failed')

fn first(xs []A!%T) -> T:
    return xs[0] !else panic('failed')

fn first_slice(xs Slice[A!%T]) -> T:
    return xs[0] !else panic('failed')

fn second(xs [2]A!%T) -> T:
    return xs[1] !else panic('failed')

fn un_opt(b Box[?A!%T]) -> T:
    return b.v.? !else panic('failed')

fn un_union(b Box[(A || B)!%T]) -> T:
    return b.v !else panic('failed')

fn un_nested(b Box[Box[A!%T]]) -> T:
    return b.v.v !else panic('failed')

fn un_open(b Box[!%T]) -> T:
    return b.v !else panic('failed')

fn value(m Map[str, A!%T]) -> T:
    return m['a'] !else panic('failed')

fn call(f fn(int) -> A!%U) -> U:
    return f(1) !else panic('failed')

fn name(n int) -> A!str:
    return 'n' + n.fmt()

t.eq(un(Box[A!int]{v: 3}), 3)
t.eq(un(Box[A!str]{v: 's'}), 's')
t.eq(first([]A!int{5, error.X}), 5)
xs := Slice[A!float]{}
xs.append(1.5)
t.eq(first_slice(xs), 1.5)
t.eq(second([2]A!int{error.X, 7}), 7)
var r A!int = 8
t.eq(un_opt(Box[?A!int]{v: r}), 8)
t.eq(un_union(Box[(A || B)!int]{v: 9}), 9)
t.eq(un_nested(Box[Box[A!int]]{v: Box[A!int]{v: 10}}), 10)
t.eq(un_open(Box[!int]{v: 11}), 11)
t.eq(value(Map[str, A!int]{a: 12}), 12)
t.eq(call(name), 'n1')

-- A value before `!` still unwraps: `!%` is the remainder of the unwrapped value.
fn half(n int) -> A!int:
    return n
t.eq(half(7)!%2, 1)
n := 3
t.eq(Box[A!int]{v: half(8)}.v!%n, 2)

--cytest: pass
