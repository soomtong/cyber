-- The temporary `^T` of the declaration is released after the borrow is marked: its `@deinit` can not free what `r`
-- borrows (N-148).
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
fn f(h ^H):
    r := &h.xs[idx(^T{id: 1})]
    print(r.*)
h := new()
armed = true
f(h)

--cytest: panic
--panic: Cannot change `g.?.xs` while a local borrows `h.xs[idx(^T{id: 1})]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():14:9 T.@deinit:
--        g.?.xs = {}
--        ^
--core:4655:9 @destruct[T]:
--        val.@deinit()
--        ^
--core:4593:13 @deinitObject[T]:
--            @destruct(T, as obj)
--            ^
--@MainPath():23:5 f:
--    r := &h.xs[idx(^T{id: 1})]
--    ^
--@MainPath():27:1 main:
--f(h)
--^
