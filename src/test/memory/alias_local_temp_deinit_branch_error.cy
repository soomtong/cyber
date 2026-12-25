-- A branch releases its temporary before the statement marks the borrow that it keeps (N-148).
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
        g.?.xs = {}
fn idx(t ^T) -> int: return t.id
fn mk() -> ^T: return ^T{id: 1}
fn new() -> ^H:
    h := ^H{xs: {}, ss: {}}
    for 0..64 |i|: h.xs.append(i)
    g = h
    return h
fn f(h ^H, c bool):
    r := if (c) &h.xs[idx(mk())] else &h.xs[0]
    print(r.*)
h := new()
f(h, true)

--cytest: error
--CompileError: `h.xs[idx(mk())]` borrows a place behind a reference, but a temporary `^T` of this statement is released before the local that keeps the borrow is checked, and its `@deinit` could change the place. Keep the temporary in a local first, or compute what needs it in a statement before this one.
--
--@MainPath():22:17:
--    r := if (c) &h.xs[idx(mk())] else &h.xs[0]
--                ^~~~~~~~~~~~~~~~
--
