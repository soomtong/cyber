-- A `scope` call gives a span inside an element of a span (`cs[0].span()`) to another call. The elements are marked
-- while that call runs, so replacing the element through a copy panics (N-230).
fn inner(scope cs [&][]str) -> scope [&]str:
    return cs[0].span()
fn g(t [&]str, ys [][]str):
    ys[0] = {'z'.repeat(40)}
    print(t[0])
fn main():
    xs := [][]str{{'a'.repeat(30)}, {'b'.repeat(30)}}
    s := xs.span()
    g(inner(s), xs)

--cytest: panic
--panic: Cannot change `ys[0]` while a call or a loop up the stack borrows `inner(s)`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():6:5 g:
--    ys[0] = {'z'.repeat(40)}
--    ^
--@MainPath():11:5 main:
--    g(inner(s), xs)
--    ^
--@MainPath(): main
