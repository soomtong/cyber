-- A method that keeps a borrow into a case payload of an element of a vector field of `self` marks the element, so
-- `self.arr.reverse()` panics (N-366 review).
type C2 enum:
    case s str
    case n int

type W:
    arr [2]C2

fn pay(scope e &C2) -> scope &str:
    return &e.*.!s

fn (&W) m():
    p := pay(&self.arr[0])
    self.arr.reverse()
    print(p.*)

fn main():
    w := W{arr: {C2.s('abc' + 'def'), C2.n(4096)}}
    w.m()

--cytest: panic
--panic: Cannot change `the order of the elements` while a local borrows `self.arr[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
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
--@MainPath():15:5 W.m:
--    self.arr.reverse()
--    ^
--@MainPath():20:5 main:
--    w.m()
--    ^
--@MainPath(): main
