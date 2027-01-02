-- A capture by borrow of a case payload in an element of a vector (`switch arr[0]: case .s |&x|`) panics when a
-- span kept in a local reorders the vector (`sp.reverse()`). The capture marks the element, as a borrow into the
-- buffer of a list is marked (N-233).
type C2 enum:
    case s str
    case n int
fn main():
    var arr [2]C2 = {C2.s('abc'), C2.n(4096)}
    sp := arr[..]
    switch arr[0]:
        case .s |&x|:
            sp.reverse()
            print(x.*)
        else:
            pass

--cytest: panic
--panic: Cannot change `the order of the elements` while a local borrows `arr[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--core:8988:13 Span.reorder_buf:
--            @borrow_check_reorder(@unsafeCast(int, self.base), self.length * type.size(T), 'the order of the elements', type.id(T))
--            ^
--core:3044:12 Span.reverse:
--    buf := self.reorder_buf()
--           ^
--@MainPath():12:13 main:
--            sp.reverse()
--            ^
--@MainPath(): main
