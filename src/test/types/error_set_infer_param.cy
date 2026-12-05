use t 'test'

-- `%E!%T` binds `E` to the error set of a result, and to `error` for an open `!T`.
type A error:
    case X
    case Y

type B error:
    case Z

fn keep(r %E!%T) -> E!T:
    return r

fn a(ok bool) -> A!int:
    if ok:
        return 1
    return error.X

fn open(ok bool) -> !str:
    if ok:
        return 'ok'
    return error.Anything

t.eq(type.name(type.of(keep(a(true)))), 'A!int')
t.eq(type.name(type.of(keep(open(true)))), '!str')
t.eq(keep(a(true))!, 1)

-- Through a function type.
fn call(f fn(bool) -> %E!%T, ok bool) -> E!T:
    return f(ok)

t.eq(type.name(type.of(call(a, false))), 'A!int')
-- The other parameters can use `E` once it is bound.
fn catch(f fn(bool) -> %E!%T, handle fn(E) -> T) -> T:
    return f(false) !else |err|:
        return handle(err)

fn on_a(err A) -> int:
    return switch err:
        case .X => 10
        case .Y => 20

t.eq(catch(a, on_a), 10)
t.eq(catch(a, |err| if (err == .Y) 2 else 1), 1)

-- A lambda keeps the set of its body. A lambda that does not fail is an open `!T`.
t.eq(type.name(type.of(call(|ok| a(ok), true))), 'A!int')
t.eq(type.name(type.of(call(|ok| 3, true))), '!int')

-- A union of sets.
fn ab(ok bool) -> (A || B)!int:
    if ok:
        return error.Z
    return error.Y

t.eq(type.name(type.of(keep(ab(true)))), '(A || B)!int')

-- A function with a closed set can return the result.
fn closed() -> A!int:
    return call(a, true)

t.eq(closed()!, 1)

-- Through a type alias.
type Op[E Any, T Any] = fn(bool) -> E!T

fn run_op(f Op[%E, %T]) -> E!T:
    return f(true)

t.eq(type.name(type.of(run_op(a))), 'A!int')
t.eq(type.name(type.of(run_op(|ok| ab(ok)))), '(A || B)!int')

-- In a parameter of a function type.
fn take_a(r A!int) -> int:
    return r !else -1

fn feed(g fn(%E!int) -> int) -> E:
    return error.X

t.eq(feed(take_a), error.X)

fn first(g fn(A!%T) -> T, v T) -> T:
    return g(v)

fn id_a(r A!int) -> int:
    return r !else 0

t.eq(first(id_a, 5), 5)

--cytest: pass
