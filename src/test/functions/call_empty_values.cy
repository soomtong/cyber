use test

-- Values of a type with no size, a struct of a `void` field and `[0]T`, in functions that run their own code (with
-- `-Dmir -Dno-inline` the code generated through the MIR, `src/mir_bc.zig`): locals, parameters, results, their
-- addresses, `?T` of them, and `spawn` of a function with no parameters (`FnTuple` with no fields).

global Count int = 0

type Empty:
    nothing void

type Pair:
    a int
    e Empty
    b int

fn note():
    Count += 1

fn tick() -> Empty:
    return Empty{nothing=note()}

fn pass_on(e Empty, n int, z [0]int) -> int:
    _ = e
    _ = z
    return n + z.len()

fn keep(x %T) -> T:
    Count += 10
    return x

fn empties(n int) -> int:
    e := tick()
    var f Empty = tick()
    f = tick()
    z := [0]int{}
    p := &e
    _ = p
    k := keep(e)
    _ = k
    return pass_on(f, n, keep(z)) + Count

fn fields() -> int:
    p := Pair{a=1, e=tick(), b=2}
    p.e = tick()
    e := p.e
    _ = e
    return p.a + p.b + Count

fn opt(x %T) -> ?T:
    return x

fn options() -> int:
    o := opt(tick())
    if o |e|:
        _ = e
        Count += 100
    var none_ ?Empty = none
    if none_ == none:
        Count += 1000
    return Count

fn repeat() -> int:
    var z [0]int = {}
    r := z ** 3
    s := [2]int{1, 2} + z
    return r.len() + s.len() + s[1]

fn work() -> int:
    return 7

Count = 0
test.eq(empties(5), 28)
Count = 0
test.eq(fields(), 5)
Count = 0
test.eq(options(), 1101)
test.eq(repeat(), 4)
test.eq((spawn work()).await(), 7)
--cytest: pass
