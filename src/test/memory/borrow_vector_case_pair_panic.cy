-- A vector of builtin structs with public fields holds their cases too (`[2]Pair[C2, int]`), so a borrow into a
-- payload of an element marks it (N-367 review).
type C2 enum:
    case s str
    case n int

fn firstp(scope ps &[2]Pair[C2, int]) -> scope &str:
    return &ps[0].left.!s

fn main():
    var ps [2]Pair[C2, int] = {Pair[C2, int]{left: C2.s('abc' + 'def'), right: 1}, Pair[C2, int]{left: C2.n(4096), right: 2}}
    p := firstp(&ps)
    ps.reverse()
    print(p.*)

--cytest: panic
--panic: Cannot change `the order of the elements` while a local borrows `firstp(&ps)`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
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
--@MainPath():13:5 main:
--    ps.reverse()
--    ^
--@MainPath(): main
