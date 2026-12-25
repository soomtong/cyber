-- The object of a trait method whose result a literal holds is marked to the end of the `return` (N-170).
type C trait:
    fn at(i int) -> scope &int
type HC:
    with C
    with NoCopy
    xs []int
fn (scope &HC) at(i int) -> scope &int: return &self.xs[i]
global g ?^HC = none
global armed bool = false
type T:
    id int
fn (&&T) @deinit():
    if armed: g.?.xs = {}
type W:
    p &int
fn pick(scope d ^Dyn[C]) -> scope W:
    t := ^T{id: 1}
    return W{p: d.at(t.id)}
h := ^HC{xs: {5, 6}}
g = h
print(pick(h).p.*)
armed = true
print(pick(h).p.*)

--cytest: panic
--panic: Cannot change `g.?.xs` while a call or a loop up the stack borrows `d`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():14:15 T.@deinit:
--    if armed: g.?.xs = {}
--              ^
--core:4655:9 @destruct[T]:
--        val.@deinit()
--        ^
--core:4593:13 @deinitObject[T]:
--            @destruct(T, as obj)
--            ^
--@MainPath():19:5 pick:
--    return W{p: d.at(t.id)}
--    ^
--@MainPath():24:7 main:
--print(pick(h).p.*)
--      ^
