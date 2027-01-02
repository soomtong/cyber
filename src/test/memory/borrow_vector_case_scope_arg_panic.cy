-- A call that takes what a `scope` call returns from a case payload of a vector element (`g(arr[0].pay(), &arr)`)
-- marks the element while it runs (N-366).
type C2 enum:
    case s str
    case n int

fn (scope &C2) pay() -> scope &str:
    return &self.*.!s
fn g(x &str, a &[2]C2):
    a.reverse()
    print(x.*)
fn main():
    var arr [2]C2 = {C2.s('abc' + 'def'), C2.n(4096)}
    g(arr[0].pay(), &arr)

--cytest: panic
--panic: Cannot change `the order of the elements` while a call or a loop up the stack borrows `arr[0]`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--core:8977:13 Span.reorder_buf:
--            @borrow_check_reorder(@unsafeCast(int, self.base), self.length * type.size(T), 'the order of the elements', type.id(T))
--            ^
--core:3033:12 Span.reverse:
--    buf := self.reorder_buf()
--           ^
--core:7384:5 Vector.reverse:
--    self[0..].reverse()
--    ^
--@MainPath():10:5 g:
--    a.reverse()
--    ^
--@MainPath():14:5 main:
--    g(arr[0].pay(), &arr)
--    ^
--@MainPath(): main
