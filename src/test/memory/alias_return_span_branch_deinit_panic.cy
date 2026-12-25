-- An element of a span that a local holds, in a literal and in a branch (N-170).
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
type W:
    p &int
fn pick(scope h ^H, c bool) -> scope W:
    t := mk()
    s := h.xs.span()
    return W{p: if (c) &s[t.id] else &s[0]}
h := new()
print(pick(h, true).p.*)
armed = true
print(pick(h, false).p.*)

--cytest: panic
--panic: Cannot change `g.?.xs` while a local borrows `h.xs`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():13:9 T.@deinit:
--        g.?.xs = {}
--        ^
--core:4758:9 @destruct[T]:
--        val.@deinit()
--        ^
--core:4696:13 @deinitObject[T]:
--            @destruct(T, as obj)
--            ^
--@MainPath():26:5 pick:
--    return W{p: if (c) &s[t.id] else &s[0]}
--    ^
--@MainPath():30:7 main:
--print(pick(h, false).p.*)
--      ^
