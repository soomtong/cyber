-- Replacing a slice through `&&[]T` frees a buffer that the slice holds alone. A borrow into its elements that came
-- in through a shared borrow of a copy (`&ys`) is checked when the buffer is freed (N-221).
type It:
    s str

fn mk(s str) -> It:
    return It{s: s.concat('!')}

fn show(o &[][]It, p &&[]It):
    t := &o.*[1][0].s
    p.* = {}
    print(t.*)

xs := [][]It{{mk('a')}, {mk('b')}}
ys := xs
show(&ys, &&xs[1])

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `o.*[1][0].s`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():11:5 show:
--    p.* = {}
--    ^
--@MainPath():16:1 main:
--show(&ys, &&xs[1])
--^
