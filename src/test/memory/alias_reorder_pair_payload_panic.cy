-- A builtin struct that holds a type argument in place (`Pair`) counts for the payload in place (N-228).
type C enum:
    case s str
    case n int

fn main():
    xs := []Pair[str, C]{{left: 'a', right: C.s('a'.repeat(30))}, {left: 'b', right: C.n(123456)}}
    ys := xs
    switch xs[0].right:
        case .s |&x|:
            ys.reverse()
            print(x.*)
        else: pass

--cytest: panic
--panic: Cannot change `the order of the elements` while a local borrows `xs[0].right`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():11:13 main:
--            ys.reverse()
--            ^
--@MainPath(): main
