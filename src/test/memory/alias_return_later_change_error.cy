-- A later call of the `return` could free what the returned value borrows (N-170).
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
type P:
    p &int
    k int
fn wipe(h ^H) -> int:
    h.xs = {}
    return 1
fn pick(scope h ^H) -> scope P:
    return P{p: &h.xs[0], k: wipe(h)}
print(pick(new()).p.*)

--cytest: error
--CompileError: `h.xs[0]` borrows a place behind a reference, but a later call, change or release of a temporary in this `return` could change the place before the caller gets the borrow. Compute what needs it in a statement before the `return`.
--
--@MainPath():28:17:
--    return P{p: &h.xs[0], k: wipe(h)}
--                ^~~~~~~~
--
