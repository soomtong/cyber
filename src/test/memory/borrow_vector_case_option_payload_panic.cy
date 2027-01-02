-- A capture by borrow of a case in the payload of an option element (`switch arr[0].?` of `[2]?C2`) marks it, so a
-- span that reorders the vector panics (N-233 review).
type C2 enum:
    case s str
    case n int
fn main():
    var arr [2]?C2 = {C2.s('abc'), none}
    sp := arr[..]
    switch arr[0].?:
        case .s |&x|:
            sp.reverse()
            print(x.*)
        else: pass

--cytest: panic
--panic: Cannot change `the order of the elements` while a local borrows `arr[0].?`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--core:8977:13 Span.reorder_buf:
--            @borrow_check_reorder(@unsafeCast(int, self.base), self.length * type.size(T), 'the order of the elements', type.id(T))
--            ^
--core:3033:12 Span.reverse:
--    buf := self.reorder_buf()
--           ^
--@MainPath():11:13 main:
--            sp.reverse()
--            ^
--@MainPath(): main
