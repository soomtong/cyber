-- A local that keeps a borrow into a case payload of an element of a vector behind a borrow parameter (`p :=
-- pay(&a[0])` of `a &[2]C2`) marks the element, so `a.reverse()` panics (N-366 review).
type C2 enum:
    case s str
    case n int

fn pay(scope e &C2) -> scope &str:
    return &e.*.!s

fn f(a &[2]C2):
    p := pay(&a[0])
    a.reverse()
    print(p.*)

fn main():
    var arr [2]C2 = {C2.s('abc' + 'def'), C2.n(4096)}
    f(&arr)

--cytest: panic
--panic: Cannot change `the order of the elements` while a local borrows `a[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--core:8964:13 Span.reorder_buf:
--            @borrow_check_reorder(@unsafeCast(int, self.base), self.length * type.size(T), 'the order of the elements', type.id(T))
--            ^
--core:3020:12 Span.reverse:
--    buf := self.reorder_buf()
--           ^
--core:7371:5 Vector.reverse:
--    self[0..].reverse()
--    ^
--@MainPath():12:5 f:
--    a.reverse()
--    ^
--@MainPath():17:5 main:
--    f(&arr)
--    ^
--@MainPath(): main
