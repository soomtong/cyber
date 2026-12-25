-- The call replaces the reference that its receiver was read from: the copy that the statement holds is the last one,
-- and its `@deinit` runs after the borrow is marked (N-148).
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
type Box:
    q ^T
fn (&T) swap(b ^Box) -> int:
    b.q = ^T{id: 2}
    return self.id
fn f(h ^H, b ^Box):
    r := &h.xs[b.q.swap(b)]
    print(r.*)
h := new()
armed = true
f(h, ^Box{q: ^T{id: 1}})

--cytest: panic
--panic: Cannot change `g.?.xs` while a local borrows `h.xs[b.q.swap(b)]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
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
--@MainPath():28:5 f:
--    r := &h.xs[b.q.swap(b)]
--    ^
--@MainPath():32:1 main:
--f(h, ^Box{q: ^T{id: 1}})
--^
