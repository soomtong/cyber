-- A `return` of a borrow marks the place only while the function releases its locals (N-170).
type T:
    id int
type H:
    with NoCopy
    xs []int
    ss []str
global g ?^H = none
global armed bool = false
fn (&&T) @deinit():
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
type C trait:
    fn at(i int) -> scope &int
fn (scope &H) at(i int) -> scope &int: return &self.xs[i]
type HC:
    with C
    with NoCopy
    xs []int
fn (scope &HC) at(i int) -> scope &int: return &self.xs[i]
fn pick(scope h ^H, k int) -> scope &int:
    t := mk()
    if k == 0: return &h.xs[t.id]
    u := ^T{id: k}
    r := &h.xs[u.id]
    if k == 1: return r
    print(t.id)
    return &h.xs[idx(mk()) + k]
fn opt(scope h ^H) -> scope !?&int:
    t := mk()
    return &h.xs[t.id]
fn first(scope d ^Dyn[C]) -> scope &int:
    t := mk()
    return d.at(t.id)
h := new()
armed = true
print("%{pick(h, 0).*} %{pick(h, 1).*} %{pick(h, 2).*} %{opt(h)!.?.*}")
print(h.ss)
h.xs = {}
print(h.xs.len())
print(first(^HC{xs: {5, 6}}).*)

--cytest: pass
--1
--1 1 3 1
--{'x'}
--0
--6
