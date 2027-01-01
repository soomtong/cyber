-- A borrow argument of a list element after an argument that is a call giving a borrow (`show(pick(&&ns), &xs[0][0],
-- xs)`) marks the element while the call runs (N-227).
fn pick(scope v &&[]int) -> scope &&int:
    return &&v[0]
fn show(a &&int, s &str, ys [][]str):
    ys[0] = {'c'}
    print(s.*)
fn main():
    xs := [][]str{{'a%{1}'.repeat(30)}, {'b'}}
    ns := []int{1, 2}
    show(pick(&&ns), &xs[0][0], xs)

--cytest: panic
--panic: Cannot change `ys[0]` while a call or a loop up the stack borrows `xs[0][0]`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():6:5 show:
--    ys[0] = {'c'}
--    ^
--@MainPath():11:5 main:
--    show(pick(&&ns), &xs[0][0], xs)
--    ^
--@MainPath(): main
