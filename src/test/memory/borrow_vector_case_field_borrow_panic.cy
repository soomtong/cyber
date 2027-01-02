-- A borrow into an element of a vector behind a borrow in a struct field (`pay(&q.a[0])` of `q := Q{a: &arr}`)
-- marks the element (N-367).
type C2 enum:
    case s str
    case n int

fn pay(scope e &C2) -> scope &str:
    return &e.*.!s

fn g(x &str, a &[2]C2):
    a.reverse()
    print(x.*)

fn id(scope a &[2]C2) -> scope &[2]C2:
    return a

fn fst(scope a &[2]C2) -> scope &str:
    return &a[0].!s

type Q:
    a &[2]C2

fn main():
    var arr [2]C2 = {C2.s('abc' + 'def'), C2.n(4096)}
    q := Q{a: &arr}
    p := pay(&q.a[0])
    arr.reverse()
    print(p.*)

--cytest: panic
--panic: Cannot change `the order of the elements` while a local borrows `q.a[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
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
--@MainPath():27:5 main:
--    arr.reverse()
--    ^
--@MainPath(): main
