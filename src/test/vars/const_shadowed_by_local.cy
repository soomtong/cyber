use test

-- A local hides a constant of the same name also where a value is needed at compile time (N-304).
const s = 5

fn g(%N int, x int) -> int:
    return N
fn g(a str, b ?int) -> int:
    return a.len() * 10

fn local_arg() -> int:
    s := 'abcd'
    return g(s, 3)
test.eq(40, local_arg())

-- Outside the function, `s` is the constant.
test.eq(5, g(s, 1))

-- A lambda sees the local of the function around it.
fn lambda_arg() -> int:
    s := 'ab'
    var f Func[fn() -> int] = fn() -> int:
        return g(s, 1)
    return f()
test.eq(20, lambda_arg())

-- A field's default value sees the names of its module, not the locals of the code that writes the literal.
type P:
    n int = s
fn field_default() -> int:
    s := 'x'
    p := P{}
    return p.n
test.eq(5, field_default())

-- A template instance made in the body resolves its own names.
type Arr[T Any]:
    v ?T = none
    xs [s]int = [s]int(7)
fn instance() -> int:
    s := 'q'
    a := Arr[int]{}
    return a.xs.len()
test.eq(5, instance())

-- A function called at compile time has its own locals.
fn sq(n int) -> int:
    s := n * n
    return s
fn ct_call() -> int:
    s := 9
    const X = sq(4)
    return X + s
test.eq(25, ct_call())

-- A local constant reads the names that are visible where it is declared: a local declared after it, or in a lambda that
-- uses it, does not hide the top-level constant.
fn local_after() -> int:
    const X = s
    s := 3
    return X + s
test.eq(8, local_after())

fn lambda_local() -> int:
    const X = s + 1
    var f Func[fn() -> int] = fn() -> int:
        s := 100
        return X + s
    return f()
test.eq(106, lambda_local())

-- A function that runs at compile time reads its own names, also when it is the function being checked.
fn rec(n int) -> int:
    if n == 0:
        return s
    if n == 1:
        s := 3
        const X = rec(0)
        return X + s
    return 0
test.eq(8, rec(1))

-- A local that hides a type also hides the values under it, not the type itself.
type Q:
    n int
const Q::k = 7
type T2:
    k int
type E enum:
    case a
    case b
fn gk(%N int, x int) -> int:
    return N
fn gk(n int, x ?int) -> int:
    return n * 100
fn ge(%V E) -> int:
    return 1
fn ge(e int) -> int:
    return e
fn member() -> int:
    Q := T2{k: 1}
    E := 30
    return gk(Q.k, 0) + ge(E)
test.eq(130, member())

-- A type position is not hidden by a local.
fn type_pos(str str) -> int:
    var y str = 'de'
    m := Map[str, int]{}
    return y.len() + m.size() + str.len()
test.eq(5, type_pos('abc'))

--cytest: pass
