use test

-- The copy of a `^Dyn[T]` receiver, of a `^T` argument and of a called function value is released when the fiber is
-- cancelled in a later argument that replaces the local (N-213).
global live int = 0

type Res:
    id int

fn mk(id int) -> ^Res:
    live += 1
    return ^Res{id: id}

fn (&Res) @deinit():
    live -= 1

type Shape trait:
    fn go(k int) -> int

type Sq:
    with Shape
    r ^Res

fn (&Sq) go(k int) -> int:
    return self.r.id * 100 + k

type Holder:
    s ^Dyn[Shape]

fn sus(k int) -> int:
    suspend
    return k

fn sets(s &&^Dyn[Shape], id int) -> int:
    suspend
    s.* = ^Sq{r: mk(id)}
    suspend
    return id

fn seth(h ^Holder, id int) -> int:
    suspend
    h.s = ^Sq{r: mk(id)}
    suspend
    return id

fn setr(r &&^Res, id int) -> int:
    suspend
    r.* = mk(id)
    suspend
    return id

fn take(r ^Res, a int, b int) -> int:
    return r.id * 100 + a * 10 + b

fn near(scope r &Res) -> scope &int:
    suspend
    return &r.id

fn takeb(r ^Res, p &int, b int) -> int:
    return r.id * 100 + p.* * 10 + b

fn adder(id int) -> Func[fn(int) -> int]:
    r := mk(id)
    return fn(k int) -> int => r.id * 100 + k

fn setf(f &&Func[fn(int) -> int], id int) -> int:
    suspend
    f.* = adder(id)
    suspend
    return id

fn work(k int, out ^Holder2):
    switch k:
        case 0:
            var s ^Dyn[Shape] = ^Sq{r: mk(1)}
            out.n = s.go(sets(&&s, 2))
        case 1:
            h := Holder{s: ^Sq{r: mk(1)}}
            out.n = h.s.go(sets(&&h.s, 2))
        case 2:
            h := ^Holder{s: ^Sq{r: mk(1)}}
            out.n = h.s.go(seth(h, 2))
        case 3:
            r := mk(1)
            out.n = take(r, 0, setr(&&r, 2))
        case 4:
            r := mk(1)
            out.n = take(r, sus(0), setr(&&r, 2))
        case 5:
            r := mk(1)
            out.n = take(r, setr(&&r, 0), sus(2))
        case 6:
            r := mk(1)
            o := Res{id: 0}
            live += 1
            out.n = takeb(r, near(&o), setr(&&r, 2))
        case 7:
            f := adder(1)
            out.n = f(setf(&&f, 2))
        case 8:
            overloaded(k, out)
        case 9:
            r := mk(1)
            v := View{p: &&r}
            out.n = take(r, 0, v + 2)
        case 10:
            r := mk(1)
            v := View{p: &&r}
            out.n = take(r, 0, v.next)
        case 11:
            r := mk(1)
            out.n = take(r, 0, -- it's replaced in the next line
                setr(&&(
                    r), 2))
        case 12:
            unused(1, out)
        else:
            r := mk(1)
            b := &&r
            out.n = take(r, sus(0), setr(b, 2))

-- An argument before a call of an overloaded function: the candidate that does not match leaves nothing held.
fn over(a int, b int) -> int:
    return 0

fn over(a ^Res, b int) -> int:
    return 0

fn over(a ^Res, b str) -> int:
    return b.len()

fn text(k int) -> str:
    suspend
    suspend
    return 'ab'

type Pair:
    r ^Res
    n int

fn overloaded(k int, out ^Holder2):
    r := mk(1)
    p := Pair{r: mk(1), n: over(r, text(2))}
    out.n = p.r.id * 100 + p.n

type Holder2:
    n int

fn unused(id int, out ^Holder2):
    f := adder(id)
    b := &&f
    out.n = f(sus(2))
    b.* = adder(5)

-- An operator and a `@get` can run code too.
type View:
    p &&^Res

fn (&&View) `+`(k int) -> int:
    return setr(self.p, k)

fn (&&View) @get(%name EvalStr) -> int:
    return setr(self.p, 2)

for 0..14 |k|:
    done := false
    steps := 0
    while !done:
        out := ^Holder2{n: 0}
        f := fiber work(k, out)
        for 0..steps + 1:
            if f.status() != .done: _ = f.resume()
        if f.status() == .done:
            test.eq(102, out.n)
            done = true
        else:
            test.eq(true, f.cancel())
        test.eq(0, live)
        steps += 1
    test.eq(true, steps >= (if (k == 12) 2 else 3))

--cytest: pass
