-- A span argument and a borrow of the same vector in one call (`f(arr, &arr)`), where the callee captures a case
-- payload of one element by borrow and reorders through the span, panics. The capture marks the element, as a borrow
-- into the buffer of a list is marked (N-233).
type C2 enum:
    case s str
    case n int

fn f(s [&]C2, t &[2]C2):
    switch t[0]:
        case .s |&x|:
            s.reverse()
            print(x.*)
        else:
            pass
fn main():
    var arr [2]C2 = {C2.s('abc' + 'def'), C2.n(4096)}
    f(arr, &arr)

--cytest: panic
--panic: Cannot change `the order of the elements` while a local borrows `t[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--core:8988:13 Span.reorder_buf:
--            @borrow_check_reorder(@unsafeCast(int, self.base), self.length * type.size(T), 'the order of the elements', type.id(T))
--            ^
--core:3044:12 Span.reverse:
--    buf := self.reorder_buf()
--           ^
--@MainPath():11:13 f:
--            s.reverse()
--            ^
--@MainPath():17:5 main:
--    f(arr, &arr)
--    ^
--@MainPath(): main
