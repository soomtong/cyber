-- An element at a computed index is marked through its whole vector, so a later argument that changes the index
-- (`bump(&&i)`) does not move the mark to another element (N-366 review).
type C2 enum:
    case s str
    case n int

fn bump(i &&int) -> int:
    i.* = 2
    return 0

fn g3(x &str, k int, a &[3]C2):
    a[0..2].reverse()
    print(x.*)

fn main():
    var arr [3]C2 = {C2.s('abc' + 'def'), C2.n(4096), C2.n(7)}
    var i int = 0
    g3(&arr[i].!s, bump(&&i), &arr)

--cytest: panic
--panic: Cannot change `the order of the elements` while a call or a loop up the stack borrows `arr[i].!s`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--core:8964:13 Span.reorder_buf:
--            @borrow_check_reorder(@unsafeCast(int, self.base), self.length * type.size(T), 'the order of the elements', type.id(T))
--            ^
--core:3020:12 Span.reverse:
--    buf := self.reorder_buf()
--           ^
--@MainPath():12:5 g3:
--    a[0..2].reverse()
--    ^
--@MainPath():18:5 main:
--    g3(&arr[i].!s, bump(&&i), &arr)
--    ^
--@MainPath(): main
