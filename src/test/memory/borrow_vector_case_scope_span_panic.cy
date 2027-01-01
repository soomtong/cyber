-- A span that a `scope` call returns (`s := sp(&&arr)`) and reorders under a capture by borrow of a case payload in
-- the vector panics. The capture marks the element, as a borrow into the buffer of a list is marked (N-233).
type C2 enum:
    case s str
    case n int
fn sp(scope a &&[2]C2) -> scope [&]C2:
    return a[..]
fn main():
    var arr [2]C2 = {C2.s('abc'), C2.n(4096)}
    s := sp(&&arr)
    switch arr[0]:
        case .s |&x|:
            s.reverse()
            print(x.*)
        else:
            pass

--cytest: panic
--panic: Cannot change `the order of the elements` while a local borrows `arr[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--core:8964:13 Span.reorder_buf:
--            @borrow_check_reorder(@unsafeCast(int, self.base), self.length * type.size(T), 'the order of the elements', type.id(T))
--            ^
--core:3020:12 Span.reverse:
--    buf := self.reorder_buf()
--           ^
--@MainPath():13:13 main:
--            s.reverse()
--            ^
--@MainPath(): main
