-- A call that takes a borrow into a case payload of an element of a vector behind a borrow parameter (`g(&a[0].!s,
-- a)`) marks the element while it runs (N-366 review).
type C2 enum:
    case s str
    case n int

fn g(x &str, a &[2]C2):
    a.reverse()
    print(x.*)

fn f(a &[2]C2):
    g(&a[0].!s, a)

fn main():
    var arr [2]C2 = {C2.s('abc' + 'def'), C2.n(4096)}
    f(&arr)

--cytest: panic
--panic: Cannot change `the order of the elements` while a call or a loop up the stack borrows `a[0].!s`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--core:8988:13 Span.reorder_buf:
--            @borrow_check_reorder(@unsafeCast(int, self.base), self.length * type.size(T), 'the order of the elements', type.id(T))
--            ^
--core:3044:12 Span.reverse:
--    buf := self.reorder_buf()
--           ^
--core:7395:5 Vector.reverse:
--    self[0..].reverse()
--    ^
--@MainPath():8:5 g:
--    a.reverse()
--    ^
--@MainPath():12:5 f:
--    g(&a[0].!s, a)
--    ^
--@MainPath():16:5 main:
--    f(&arr)
--    ^
--@MainPath(): main
