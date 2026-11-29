use t 'test'

-- A lambda that is checked more than once (a body with `!` and no declared return type, the argument of an overload
-- that it does not fit) leaves the borrows of the local that it copies as they were.
fn chk(n int) -> !int:
    if n < 0: return error.Neg
    return n

fn apply(f Func[fn(int) -> int]) -> int:
    return f(1)

fn apply(f Func[fn(int) -> str]) -> str:
    return f(1)

fn infer_ret() -> !int:
    total := 5
    r := &total
    f := fn(x int) => chk(x + total)!
    return r.* + f(1)!

fn overload() -> str:
    total := 5
    r := &total
    s := apply(|x| '%{x + total}')
    return '%{r.*} %{s}'

t.eq(infer_ret()!, 11)
t.eq(overload(), '5 6')

-- At the top level.
total := 5
r := &total
f := fn(x int) => chk(x + total)!
t.eq(r.*, 5)
t.eq(f(1)!, 6)

--cytest: pass
