-- `remove` and `clear` through `&&[]T` free elements of a buffer that the slice holds alone (N-221).
type It:
    s str

fn mk(s str) -> It:
    return It{s: s.concat('!')}

fn drop(p &&[]It, o &[][]It):
    t := &o.*[1][1].s
    p.*.remove(0)
    print(t.*)

xs := [][]It{{mk('a')}, {mk('b'), mk('c')}}
ys := xs
drop(&&xs[1], &ys)

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `o.*[1][1].s`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():10:5 drop:
--    p.*.remove(0)
--    ^
--@MainPath():15:1 main:
--drop(&&xs[1], &ys)
--^
