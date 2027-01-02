-- A call that takes what a `scope` function lent a whole vector returns (`g(fst(&arr), &arr)`) marks the vector
-- while it runs (N-367).
type C2 enum:
    case s str
    case n int

fn pay(scope e &C2) -> scope &str:
    return &e.*.!s

fn g(x &str, a &[2]C2):
    a.reverse()
    print(x.*)

fn id(scope a &[2]C2) -> scope &[2]C2:
    return a

fn fst(scope a &[2]C2) -> scope &str:
    return &a[0].!s

fn main():
    var arr [2]C2 = {C2.s('abc' + 'def'), C2.n(4096)}
    g(fst(&arr), &arr)

--cytest: panic
--panic: Cannot change `the order of the elements` while a call or a loop up the stack borrows `fst(&arr)`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--core:8979:13 Span.reorder_buf:
--            @borrow_check_reorder(@unsafeCast(int, self.base), self.length * type.size(T), 'the order of the elements', type.id(T))
--            ^
--core:3035:12 Span.reverse:
--    buf := self.reorder_buf()
--           ^
--core:7386:5 Vector.reverse:
--    self[0..].reverse()
--    ^
--@MainPath():11:5 g:
--    a.reverse()
--    ^
--@MainPath():22:5 main:
--    g(fst(&arr), &arr)
--    ^
--@MainPath(): main
