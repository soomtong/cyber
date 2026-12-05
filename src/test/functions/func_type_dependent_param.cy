use t 'test'

-- A function type that names a template parameter only in its return type (`fn() -> T`) takes a lambda once `T`
-- is bound by an argument before it.
fn run(%T type, op fn() -> T) -> T:
    return op()

fn run_func(%T type, op Func[fn() -> T]) -> T:
    return op()

fn run_borrow(%T type, op &OpaqueFunc[fn() -> T]) -> T:
    return op()

fn apply(x %T, op &OpaqueFunc[fn(T) -> T]) -> T:
    return op(x)

fn three() -> int:
    return 3

t.eq(run(int, |_| 3), 3)
t.eq(run_func(int, |_| 3), 3)
t.eq(run_borrow(int, |_| 3), 3)
t.eq(run_borrow(int, three), 3)
t.eq(apply(2, |x| x + 1), 3)

-- With a block, the result type is the parameter's.
n := ^0
s := run_borrow(str, |_|):
    n.* += 1
    return 'n%{n.*}'
t.eq(s, 'n1')

-- A borrowed function is called without `.*`.
fn call_twice(f &OpaqueFunc[fn(int) -> int], x int) -> int:
    return f(f(x))

fn call_ex(f &&Func[fn(int) -> int], x int) -> int:
    return f(x)

t.eq(call_twice(|x| x * 2, 3), 12)
k := 5
var fx Func[fn(int) -> int] = |x| x + k
t.eq(call_ex(&&fx, 1), 6)

--cytest: pass
