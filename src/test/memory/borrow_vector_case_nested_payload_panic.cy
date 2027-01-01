-- A capture by borrow of a case inside the payload of a vector element (`switch arr[0].!inner`) marks that payload,
-- so a span that reorders the vector panics (N-233 review).
type C2 enum:
    case s str
    case n int
type O enum:
    case inner C2
    case z int
fn main():
    var arr [2]O = {O.inner(C2.s('abc')), O.z(4096)}
    sp := arr[..]
    switch arr[0].!inner:
        case .s |&x|:
            sp.reverse()
            print(x.*)
        else: pass

--cytest: panic
--panic: Cannot change `the order of the elements` while a local borrows `arr[0].!inner`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--core:8964:13 Span.reorder_buf:
--            @borrow_check_reorder(@unsafeCast(int, self.base), self.length * type.size(T), 'the order of the elements', type.id(T))
--            ^
--core:3020:12 Span.reverse:
--    buf := self.reorder_buf()
--           ^
--@MainPath():14:13 main:
--            sp.reverse()
--            ^
--@MainPath(): main
