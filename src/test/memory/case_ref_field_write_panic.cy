-- The field of a reference target holds a case. A write through another reference to the same target is checked at
-- runtime against the borrow into the payload (N-231).
type C enum:
    case f fn() -> int
    case n int
fn one() -> int:
    return 1
type H:
    c C
    n int

fn main():
    h := ^H{c: C.f(one), n: 1}
    h2 := h
    switch h.c:
        case .f |&x|:
            h2.c = C.n(123456)
            print(x.*())
        else: pass

--cytest: panic
--panic: Cannot change `h2.c` while a local borrows `h.c`, which shares its memory, because the borrow would point to the payload of another case. Change it after the last use of that local.
--
--[trace]
--@MainPath():17:13 main:
--            h2.c = C.n(123456)
--            ^
--@MainPath(): main
