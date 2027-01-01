-- A generic method that reorders a vector (`arr.sort_by_key(key)`) under a capture by borrow of a case payload in
-- it panics. The capture marks the element, as a borrow into the buffer of a list is marked (N-233).
type C2 enum:
    case s str
    case n int
fn key(c C2) -> int:
    return 0
fn main():
    var arr [2]C2 = {C2.s('abc'), C2.n(4096)}
    switch arr[0]:
        case .s |&x|:
            arr.sort_by_key(key)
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
--core:2814:12 Span.sort_by_key:
--    buf := self.reorder_buf()
--           ^
--core:7363:5 Vector.sort_by_key:
--    self[0..].sort_by_key(key)
--    ^
--@MainPath():12:13 main:
--            arr.sort_by_key(key)
--            ^
--@MainPath(): main
