-- Temporaries that are released after the borrow is marked (N-148): a `@deinit` that changes something else, a closure,
-- one in a loop, and a local that keeps the temporary.
type T:
    id int
global dropped int = 0
type H:
    with NoCopy
    xs []int
    ss []str
global g ?^H = none
global armed bool = false
fn (&&T) @deinit():
    dropped += 1
    if armed:
        armed = false
        g.?.ss = {'x'}
fn idx(t ^T) -> int: return t.id
fn mk() -> ^T: return ^T{id: 1}
fn new() -> ^H:
    h := ^H{xs: {}, ss: {}}
    for 0..64 |i|: h.xs.append(i)
    g = h
    return h
fn ap(f &OpaqueFunc[fn(int) -> int]) -> int: return f(1)
fn f(h ^H, k int):
    r := &h.xs[idx(mk())]
    print("%{r.*} %{dropped}")
    s := &h.xs[ap(fn(a int) => a + k)]
    print(s.*)
    t := mk()
    u := &h.xs[idx(t)]
    print("%{u.*} %{dropped}")
    for 0..3 |i|:
        v := &h.xs[idx(mk()) + i]
        print("%{v.*} %{dropped}")
    v := &h.xs[0]
    v = &h.xs[idx(mk())]
    print("%{v.*} %{dropped}")
h := new()
armed = true
f(h, 1)
h.xs = {}
print(dropped)
print(h.ss)

--cytest: pass
--1 1
--2
--1 1
--1 2
--2 3
--3 4
--1 5
--6
--{'x'}
