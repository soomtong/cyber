-- A local that keeps what a `scope` call returns from a case payload of a vector element (`p := pay(&arr[0])`)
-- marks the element, so `arr.reverse()` panics (N-366).
type C2 enum:
    case s str
    case n int

fn pay(scope e &C2) -> scope &str:
    return &e.*.!s
fn main():
    var arr [2]C2 = {C2.s('abc' + 'def'), C2.n(4096)}
    p := pay(&arr[0])
    arr.reverse()
    print(p.*)

--cytest: panic
--panic: Cannot change `the order of the elements` while a local borrows `arr[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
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
--@MainPath():12:5 main:
--    arr.reverse()
--    ^
--@MainPath(): main
