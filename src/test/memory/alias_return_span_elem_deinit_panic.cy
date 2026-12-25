-- The element of a span that a local holds: the mark of the span lasts to the end of the `return` (N-170).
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
fn pick(scope h ^H) -> scope &int:
    t := mk()
    s := h.xs.span()
    return &s[t.id]
h := new()
armed = true
print(pick(h).*)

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
--@MainPath():24:5 pick:
--    return &s[t.id]
--    ^
--@MainPath():27:7 main:
--print(pick(h).*)
--      ^
