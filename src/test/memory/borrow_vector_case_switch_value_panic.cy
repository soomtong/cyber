-- A local that keeps the value of a `switch` that borrows a case payload of a vector element (`p := switch arr[0]:
-- case .s |&x| => x`) marks the element, so `arr.reverse()` panics (N-366).
type C2 enum:
    case s str
    case n int

fn main():
    var arr [2]C2 = {C2.s('abc' + 'def'), C2.n(4096)}
    K := 'zzz'
    p := switch arr[0]:
        case .s |&x| => x
        else => &K
    arr.reverse()
    print(p.*)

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
--core:7371:5 Vector.reverse:
--    self[0..].reverse()
--    ^
--@MainPath():13:5 main:
--    arr.reverse()
--    ^
--@MainPath(): main
