-- `alias_local_temp_deinit_panic.cy` for an assignment (N-148).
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
    ys := []int{5}
    r := &ys[0]
    r = &h.xs[idx(mk())]
    print(r.*)
h := new()
armed = true
f(h)

--cytest: panic
--panic: Cannot change `g.?.xs` while a local borrows `h.xs[idx(mk())]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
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
--@MainPath():24:5 f:
--    r = &h.xs[idx(mk())]
--    ^
--@MainPath():28:1 main:
--f(h)
--^
