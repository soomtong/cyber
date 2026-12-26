-- A loop copies an element that is a borrow: the copy is checked like the vector that it came from (N-170).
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
    v := [2]&int{&h.xs[0], &h.xs[1]}
    for v[..] |x|:
        if x.* == t.id: return x
    return v[0]
h := new()
print(pick(h).*)
armed = true
print(pick(h).*)

--cytest: panic
--panic: Cannot change `g.?.xs` while a local borrows `h.xs[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():13:9 T.@deinit:
--        g.?.xs = {}
--        ^
--core:4931:9 @destruct[T]:
--        val.@deinit()
--        ^
--core:4869:13 @deinitObject[T]:
--            @destruct(T, as obj)
--            ^
--@MainPath():25:25 pick:
--        if x.* == t.id: return x
--                        ^
--@MainPath():30:7 main:
--print(pick(h).*)
--      ^
