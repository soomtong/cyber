use test

-- A `^T` or a function value in a local is passed without counting it. When a later argument replaces it, the call
-- still gets the object that was read, and that object is destructed at the end of the statement (N-211).
global log str = ''

type Res:
    id int
    name str

fn (&Res) @deinit():
    log += 'd%{self.id} '

fn mk(id int) -> ^Res:
    return ^Res{id: id, name: 'r%{id}'}

fn set(r &&^Res, id int) -> int:
    r.* = mk(id)
    return id

fn show(r ^Res, k int) -> int:
    log += '%{r.name}:%{k} '
    return k

fn last(k int, r ^Res, j int):
    log += '%{k}:%{r.name}:%{j} '

fn gshow(r ^Res, k %T) -> T:
    log += 'g%{r.name}:%{k} '
    return k

fn check(exp str):
    test.eq(exp, log)
    log = ''

fn plain():
    r := mk(1)
    _ = show(r, set(&&r, 2))
    log += '. '
plain()
check('r1:2 d1 . d2 ')

fn generic():
    r := mk(1)
    _ = gshow(r, set(&&r, 2))
generic()
check('gr1:2 d1 d2 ')

fn nested():
    r := mk(1)
    _ = show(r, show(r, set(&&r, 2)))
nested()
check('r1:2 r1:2 d1 d2 ')

-- The two reads of `r` see what it holds then.
fn twice():
    r := mk(1)
    _ = show(r, set(&&r, 2) + show(r, set(&&r, 3)))
twice()
check('r2:3 r1:5 d2 d1 d3 ')

-- Through a borrow that a local keeps.
fn through():
    r := mk(1)
    b := &&r
    _ = show(r, set(b, 2))
through()
check('r1:2 d1 d2 ')

-- With a statement in the middle of the call.
fn opt(k int) -> ?int:
    if k > 3: return none
    return k

fn branch(c bool):
    r := mk(1)
    _ = show(r, if (c) set(&&r, 2) else 5)
    last(opt(7) ?else 8, r, set(&&r, 3))
branch(true)
check('r1:2 d1 8:r2:3 d2 d3 ')
branch(false)
check('r1:5 8:r1:3 d1 d3 ')

fn fail(r &&^Res) -> !int:
    r.* = mk(9)
    return error.Fail

fn pass_():
    log += 'failed '

fn early() -> !void:
    r := mk(1)
    _ = show(r, fail(&&r)!)
early() !else pass_()
check('d1 d9 failed ')

-- A method, a function value and a trait method.
type Area trait:
    fn area(r ^Res, k int) -> int

type Sq:
    with Area
    n int

fn (&Sq) area(r ^Res, k int) -> int:
    return show(r, k)

fn calls():
    r := mk(1)
    s := ^Sq{n: 1}
    _ = s.area(r, set(&&r, 2))
    var a ^Dyn[Area] = s
    _ = a.area(r, set(&&r, 3))
    f := show
    _ = f(r, set(&&r, 4))
calls()
check('r1:2 d1 r2:3 d2 r3:4 d3 d4 ')

-- A function value.
fn adder(id int) -> Func[fn(int) -> int]:
    r := mk(id)
    return fn(k int) -> int => r.id + k

fn setf(f &&Func[fn(int) -> int], id int) -> int:
    f.* = adder(id)
    return id

fn apply(f Func[fn(int) -> int], k int) -> int:
    return f(k)

fn funcs():
    f := adder(100)
    log += '%{apply(f, setf(&&f, 7))} '
    log += '%{f(setf(&&f, 8))} '
funcs()
check('107 d100 15 d7 d8 ')

-- The result can borrow from the argument when nothing replaces it.
fn pick(scope r ^Res, k int) -> scope &str:
    return &r.name

fn borrowed(c bool) -> str:
    r := mk(1)
    a := pick(r, if (c) 1 else 2)
    b := pick(r, opt(5) ?else 9)
    return a.* + b.*
test.eq('r1r1', borrowed(true))

fn id(k int) -> int:
    return k

fn words(s str) -> int:
    return s.len()

-- `b` can replace `r`, but the later argument does not use it. The text `&&r` in a string is not a borrow.
fn untouched() -> str:
    r := mk(1)
    b := &&r
    a := pick(r, id(1))
    s := a.*
    b.* = mk(2)
    c := pick(r, words('set(&&r)'))
    return s + c.*
test.eq('r1r2', untouched())

-- The function is an element of a list, and an argument replaces the list or the element.
fn setfs(fs &&[]Func[fn(int) -> int], id int) -> int:
    fs.* = {adder(id)}
    return id

fn elements():
    fs := []Func[fn(int) -> int]{adder(200)}
    log += '%{fs[0](setfs(&&fs, 5))} '
    log += '%{fs[0](1)} '
elements()
check('d1 d1 d2 205 d200 6 d5 ')

-- Or in a field of what a call returns a borrow of.
type Handler:
    f Func[fn(int) -> int]

fn firstOf(scope hs &[]Handler) -> scope &Handler:
    return &hs[0]

fn setHandlers(hs &&[]Handler, id int) -> int:
    hs.* = {Handler{f: adder(id)}}
    return id

fn returned():
    hs := []Handler{Handler{f: adder(200)}}
    log += '%{firstOf(&hs).f(setHandlers(&&hs, 5))} '
    log += '%{hs[0].f(setHandlers(&&hs, 7))} '
returned()
check('205 d200 12 d5 d7 ')

-- The function itself replaces the reference, through a value that holds an exclusive borrow of it.
type View:
    p &&^Res

fn showv(r ^Res, v View) -> int:
    v.p.* = mk(6)
    log += '%{r.name} '
    return 0

fn vshow(v View, r ^Res) -> int:
    v.p.* = mk(7)
    log += '%{r.name} '
    return 0

fn views():
    r := mk(5)
    v := View{p: &&r}
    _ = showv(r, v)
    _ = vshow(v, r)
    _ = vshow(View{p: &&r}, r)
views()
check('r5 d5 r6 d6 r7 d7 d7 ')

-- So can a trait method.
type Turn trait:
    fn go(t &&^Dyn[Turn]) -> int

type Wheel:
    with Turn
    id int
    name str

fn (&Wheel) @deinit():
    log += 'd%{self.id} '

fn (&Wheel) go(t &&^Dyn[Turn]) -> int:
    t.* = ^Wheel{id: 9, name: 'n%{self.id}'}
    log += '%{self.name} '
    return self.id

fn method():
    var t ^Dyn[Turn] = ^Wheel{id: 8, name: 's%{8}'}
    b := &&t
    _ = t.go(b)
    _ = t.go(&&t)
method()
check('s8 d8 n8 d9 d9 ')

-- Or it replaces the reference through a pointer that was made first.
fn pshow(p Ptr[^Res], r ^Res) -> int:
    p.* = mk(7)
    log += '%{r.name} '
    return 0

fn pointer():
    r := mk(5)
    _ = pshow(*r, r)
pointer()
check('r5 d5 d7 ')

-- A borrow that cannot reach the reference makes no copy, so the result can borrow from it.
type Ctx:
    n int

fn pickk(k &&int, scope r ^Res) -> scope &str:
    k.* += 1
    return &r.name

fn unrelated(c &Ctx):
    r := mk(1)
    n := 1
    b := &&r
    k := &&n
    x := pickk(k, r)
    test.eq('r1', x.*)
    y := pick(r, c.n)
    test.eq('r1', y.*)
    _ = set(b, 2)
unrelated(&Ctx{n: 1})
check('d1 d2 ')

-- A constant of the compile time names no local.
const K = 4
fn constant() -> str:
    r := mk(1)
    a := pick(r, #{K})
    return a.*
test.eq('r1', constant())

--cytest: pass
