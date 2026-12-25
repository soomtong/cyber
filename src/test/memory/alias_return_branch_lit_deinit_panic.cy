-- A literal in a branch, and a conversion to an option (N-170).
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
fn (scope &H) at(i int) -> scope &int: return &self.xs[i]
fn conv(scope h ^H) -> scope ?W:
    t := mk()
    r := &h.xs[t.id]
    return ?W(W{p: r})
fn pick(scope h ^H) -> scope W:
    t := mk()
    return if (t.id == 1) W{p: h.at(1)} else W{p: h.at(2)}
h := new()
print(conv(h).?.p.*)
print(pick(h).p.*)
armed = true
print(pick(h).p.*)

--cytest: panic
--panic: Cannot change `g.?.xs` while a local borrows `h`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():13:9 T.@deinit:
--        g.?.xs = {}
--        ^
--core:4655:9 @destruct[T]:
--        val.@deinit()
--        ^
--core:4593:13 @deinitObject[T]:
--            @destruct(T, as obj)
--            ^
--@MainPath():30:5 pick:
--    return if (t.id == 1) W{p: h.at(1)} else W{p: h.at(2)}
--    ^
--@MainPath():35:7 main:
--print(pick(h).p.*)
--      ^
