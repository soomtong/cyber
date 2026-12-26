-- The code of an index in an earlier argument runs before the mark of a later borrow argument, which is still marked (N-56).
fn change(v &&[]int) -> int:
    v[1] = 5
    return 0
fn show(a &&int, s &str, ys [][]str):
    ys[0] = {'c'}
    print(s.*)
fn main():
    xs := [][]str{{'a%{1}'.repeat(30)}, {'b'}}
    ns := []int{1, 2}
    ms := []int{0, 0}
    show(&&ns[change(&&ms)], &xs[0][0], xs)

--cytest: panic
--panic: Cannot change `ys[0]` while a call or a loop up the stack borrows `xs[0][0]`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():6:5 show:
--    ys[0] = {'c'}
--    ^
--@MainPath():12:5 main:
--    show(&&ns[change(&&ms)], &xs[0][0], xs)
--    ^
--@MainPath(): main
