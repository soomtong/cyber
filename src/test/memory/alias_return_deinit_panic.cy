-- The locals and the temporaries of a function are released after the borrow that it returns is computed: a `@deinit` that
-- changes the borrowed place panics (N-170).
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
    return &h.xs[idx(^T{id: 1})]
h := new()
armed = true
print(pick(h).*)

--cytest: panic
--panic: Cannot change `g.?.xs` while a local borrows `h.xs[idx(^T{id: 1})]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():14:9 T.@deinit:
--        g.?.xs = {}
--        ^
--core:4758:9 @destruct[T]:
--        val.@deinit()
--        ^
--core:4696:13 @deinitObject[T]:
--            @destruct(T, as obj)
--            ^
--@MainPath():23:5 pick:
--    return &h.xs[idx(^T{id: 1})]
--    ^
--@MainPath():26:7 main:
--print(pick(h).*)
--      ^
