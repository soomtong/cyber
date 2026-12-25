-- A loop or an `if` that unwraps an option moves a `str`, a `^T`, a `^Dyn[T]` or a function value out of it. The capture
-- is then like any local: it ends with its block, at a new assignment, or where it is moved to. Another payload is
-- copied.
type R:
    n int
fn (&R) @deinit():
    print('deinit %{self.n}')

type It:
    i int
fn (&&It) next() -> ?^R:
    if self.i == 3: return none
    self.i += 1
    return ^R{n: self.i}

type Box:
    n int
fn (&Box) iterator() -> It:
    return It{i: self.n}
fn (&Box) next(cur &&It) -> ?^R:
    return cur.next()

type T trait:
    fn name(k int) -> str
type A:
    with T
    n int
fn (&A) name(k int) -> str:
    if k == 0: return 'A%{self.n}'
    return self.name(k-1) + '.'
fn (&A) @deinit():
    print('deinit A%{self.n}')

fn mk(n int) -> ?^Dyn[T]:
    if n > 2: return none
    return ^A{n: n}

fn f() -> int:
    it := Box{n: 0}
    for it |x|:
        y := ^R{n: 10 + x.n}
        if x.n == 2: continue
        print('body %{x.n} %{y.n}')
    if mk(1) |d|:
        z := ^R{n: 100}
        print(d.name(2))
    else:
        print('none')
    if mk(5) |d|:
        print(d.name(0))
    else:
        print('none')
    i := 0
    while mk(i) |d|:
        i += 1
        e := d
        if i == 2:
            print('ret')
            return i
        print(e.name(1))
    return 0
fn again():
    if mk(1) |d|:
        d = ^A{n: 2}
        print('after assign')
    if mk(1) |d|:
        begin:
            t := move d
        print('after block')
    -- The call keeps the object that it read, and nothing else does (N-211).
    if mk1() |r|:
        show(r, set(&&r))
        print('after show')
    if mk1() |r|:
        r = ^R{n: 60}
        print('after ref assign')
    if mkf(1) |f|:
        print(f(setf(&&f)))
        print('after func %{f(0)}')
fn mk1() -> ?^R: return ^R{n: 1}
fn show(p ^R, k int):
    print('show %{p.n} %{k}')
fn set(r &&^R) -> int:
    r.* = ^R{n: 50}
    return 1
fn adder(n int) -> Func[fn(int) -> int]:
    r := ^R{n: n}
    return fn(x int) -> int => x + r.n
fn mkf(n int) -> ?Func[fn(int) -> int]: return adder(n)
fn setf(f &&Func[fn(int) -> int]) -> int:
    f.* = adder(70)
    return 1
print(f())
again()
xs := []^Dyn[T]{^A{n: 7}, ^A{n: 8}}
keep := []^Dyn[T]{}
for xs |x|:
    keep << x
xs = {}
print(keep[1].name(3))
opt := ?str('ab'.repeat(20))
if opt |s|:
    opt = none
    print(s)
g := mk(2)
if g |d|:
    g = none
    print(d.name(1))
fs := []Func[fn(int) -> int]{}
for 0..3 |i|: fs << |x| x + i
sum := 0
for fs |fun|: sum += fun(1)
print(sum)

--cytest: pass
--body 1 11
--deinit 11
--deinit 1
--deinit 12
--deinit 2
--body 3 13
--deinit 13
--deinit 3
--A1..
--deinit 100
--deinit A1
--none
--A0.
--deinit A0
--ret
--deinit A1
--2
--deinit A1
--after assign
--deinit A2
--deinit A1
--after block
--show 1 1
--deinit 1
--after show
--deinit 50
--deinit 1
--after ref assign
--deinit 60
--2
--deinit 1
--after func 70
--deinit 70
--A8...
--abababababababababababababababababababab
--A2.
--deinit A2
--6
--deinit A7
--deinit A8
