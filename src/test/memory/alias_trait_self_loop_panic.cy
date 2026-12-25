-- A trait method called on a `^Dyn[T]` marks the object while it runs, as one on a `^T` does (N-158).
type Fst trait:
    fn items() -> scope [&]str
    fn wipe()
    fn walk():
        for self.items() |x|:
            self.wipe()
            print(x)
type H:
    with Fst
    xs []str
fn (scope &H) items() -> scope [&]str:
    return self.xs.span()
fn (&H) wipe():
    g.xs = {'zz'}
global g ^H = ^H{xs: {'a'.repeat(30), 'b'.repeat(30)}}
fn go(d ^Dyn[Fst]): d.walk()
go(g)

--cytest: panic
--panic: Cannot change `g.xs` while a call or a loop up the stack borrows `d`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():15:5 H.wipe:
--    g.xs = {'zz'}
--    ^
--@MainPath():7:13 H.walk:
--            self.wipe()
--            ^
--@MainPath():17:21 go:
--fn go(d ^Dyn[Fst]): d.walk()
--                    ^
--@MainPath():18:1 main:
--go(g)
--^
