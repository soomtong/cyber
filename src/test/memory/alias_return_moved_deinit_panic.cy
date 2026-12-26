-- A `return` moves a local that holds a borrow: the mark of the borrow lasts to the end of the `return` (N-170).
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
    s str
fn pick(scope h ^H) -> scope &int: return &h.xs[1]
fn wrap(scope h ^H) -> scope W:
    t := mk()
    w := W{p: &h.xs[t.id], s: 'a'.repeat(40)}
    return w
h := new()
print(pick(h).*)
print(wrap(h).p.*)
armed = true
print(wrap(h).p.*)

--cytest: panic
--panic: Cannot change `g.?.xs` while a local borrows `h.xs[t.id]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():13:9 T.@deinit:
--        g.?.xs = {}
--        ^
--core:4894:9 @destruct[T]:
--        val.@deinit()
--        ^
--core:4832:13 @deinitObject[T]:
--            @destruct(T, as obj)
--            ^
--@MainPath():28:5 wrap:
--    return w
--    ^
--@MainPath():33:7 main:
--print(wrap(h).p.*)
--      ^
