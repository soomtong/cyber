-- A local that keeps what a `scope` method of the owner of a vector returns (`p := w.first()` of `&self.arr[0].!s`)
-- marks the owner (N-367).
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

type W:
    arr [2]C2

fn (scope &W) first() -> scope &str:
    return &self.arr[0].!s

fn main():
    w := W{arr: {C2.s('abc' + 'def'), C2.n(4096)}}
    p := w.first()
    w.arr.reverse()
    print(p.*)

--cytest: panic
--panic: Cannot change `the order of the elements` while a local borrows `w.first()`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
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
--@MainPath():29:5 main:
--    w.arr.reverse()
--    ^
--@MainPath(): main
