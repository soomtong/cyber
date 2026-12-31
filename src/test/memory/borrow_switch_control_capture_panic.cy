-- A local that keeps a capture of a `switch` expression marks what the control borrowed, also when the control is a
-- branch expression (N-322).
type Ch enum:
    case s []int
    case n int
fn put(a &&Ch):
    a.* = Ch.s({100, 101})
fn main():
    xs := [][]Ch{{Ch.s({1, 2})}, {Ch.s({50, 51})}}
    ys := xs
    zs := []int{9}
    k := 0
    v := switch (if (k == 0) &ys[0][0] else &ys[1][0]).*:
        case .s |&x| => &x[0]
        else => &zs[0]
    print(v.*)
    put(&&xs[0][0])
    print(v.*)

--cytest: panic
--panic: Cannot change `xs[0][0]` while a local borrows `ys[0][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():17:9 main:
--    put(&&xs[0][0])
--        ^
--@MainPath(): main
