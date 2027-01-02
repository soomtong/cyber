-- A write through a span of the vector (`a[0..1].set(C2.n(7))`) over an element whose case payload is captured by
-- borrow panics. The capture marks the element, as a borrow into the buffer of a list is marked (N-233).
type C2 enum:
    case s str
    case n int

fn seta(a &[2]C2):
    a[0..1].set(C2.n(7))
fn main():
    var arr [2]C2 = {C2.s('abc' + 'def'), C2.n(4096)}
    switch arr[0]:
        case .s |&x|:
            seta(&arr)
            print(x.*)
        else:
            pass

--cytest: panic
--panic: Cannot change `a PtrSpan element` while a local borrows `arr[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--core:9000:9 PtrSpan.elem_to_set:
--        @borrow_check(@unsafeCast(int, self.ptr + idx), type.size(T), 'a PtrSpan element')
--        ^
--core:9009:5 PtrSpan.set_elem:
--    self.elem_to_set(idx).* = move val
--    ^
--core:7951:13 PtrSpan.set:
--            self.set_elem(i, val)
--            ^
--core:2811:5 Span.set:
--    @unsafeCast(&PtrSpan[T], self).set(val)
--    ^
--@MainPath():8:5 seta:
--    a[0..1].set(C2.n(7))
--    ^
--@MainPath():13:13 main:
--            seta(&arr)
--            ^
--@MainPath(): main
