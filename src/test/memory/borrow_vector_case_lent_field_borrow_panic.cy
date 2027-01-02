-- A `scope` call lent a struct that holds a borrow of a vector of case elements (`firstq(&q)` of `q := Q{a: &arr}`,
-- also a literal `firstv(Q{a: &arr})`) marks the vector behind the borrow (N-367 review).
type C2 enum:
    case s str
    case n int

type Q:
    a &[2]C2

fn firstv(scope q Q) -> scope &str:
    return &q.a[0].!s

fn main():
    var arr [2]C2 = {C2.s('abc' + 'def'), C2.n(4096)}
    p := firstv(Q{a: &arr})
    arr.reverse()
    print(p.*)

--cytest: panic
--panic: Cannot change `the order of the elements` while a local borrows `firstv(Q{a: &arr})`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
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
--@MainPath():16:5 main:
--    arr.reverse()
--    ^
--@MainPath(): main
