-- The same for a branch, where the mark of the call ends with the branch (N-170).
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
fn pick(scope d ^Dyn[C]) -> scope &int:
    t := ^T{id: 1}
    return if (t.id == 1) d.at(1) else d.at(0)
h := ^HC{xs: {5, 6}}
g = h
print(pick(h).*)
armed = true
print(pick(h).*)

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
--    return if (t.id == 1) d.at(1) else d.at(0)
--    ^
--@MainPath():24:7 main:
--print(pick(h).*)
--      ^
