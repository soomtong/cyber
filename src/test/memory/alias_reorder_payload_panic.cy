-- A borrow capture of a `switch` case points into the payload of a slot. A reorder through a copy would put another
-- case in the slot, so it panics even when the borrow holds all the elements (N-228).
type C enum:
    case s str
    case n int

fn main():
    xs := []C{C.s('a'.repeat(30)), C.n(123456)}
    ys := xs
    switch xs[0]:
        case .s |&x|:
            ys.reverse()
            print(x.*)
        else: pass

--cytest: panic
--panic: Cannot change `the order of the elements` while a local borrows `xs[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():12:13 main:
--            ys.reverse()
--            ^
--@MainPath(): main
