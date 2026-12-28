-- An element that owns no memory and holds a case is not freed when the slice shrinks, but a later append writes another
-- case over it. Shrinking a buffer that the slice holds alone through `&&[]T` is checked (N-221).
fn one() -> int:
    return 1

type Ch enum:
    case f fn() -> int
    case n int

fn show(o &[][]Ch, p &&[]Ch):
    switch o.*[1][0]:
        case .f |&x|:
            p.*.size_down(0)
            p.* << Ch.n(12345)
            print(x.*())
        else: pass

xs := [][]Ch{{Ch.n(1)}, {Ch.f(one)}}
ys := xs
show(&ys, &&xs[1])

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `o.*[1][0]`, which shares its memory, because the borrow would point to the payload of another case. Change it after the last use of that local.
--
--[trace]
--@MainPath():13:13 show:
--            p.*.size_down(0)
--            ^
--@MainPath():20:1 main:
--show(&ys, &&xs[1])
--^
