-- A capture by borrow of a control read through a borrow local (`switch e.*` of `e := &arr[0]`) panics when a span
-- reorders the vector: the local `e` marks the element, and so does the capture (N-233 review, N-366).
type C2 enum:
    case s str
    case n int
fn main():
    var arr [2]C2 = {C2.s('abc'), C2.n(4096)}
    sp := arr[..]
    e := &arr[0]
    switch e.*:
        case .s |&x|:
            sp.reverse()
            print(x.*)
        else: pass

--cytest: panic
--panic: Cannot change `the order of the elements` while a local borrows `arr[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--core:8977:13 Span.reorder_buf:
--            @borrow_check_reorder(@unsafeCast(int, self.base), self.length * type.size(T), 'the order of the elements', type.id(T))
--            ^
--core:3033:12 Span.reverse:
--    buf := self.reorder_buf()
--           ^
--@MainPath():12:13 main:
--            sp.reverse()
--            ^
--@MainPath(): main
