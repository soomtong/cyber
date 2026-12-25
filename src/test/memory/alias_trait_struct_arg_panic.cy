-- A `&Dyn[T]` in a struct literal argument borrows the place like a `&T` there (N-43).
type Fst trait:
    fn items() -> scope [&]str
type H:
    with Fst
    xs []str
fn (scope &H) items() -> scope [&]str:
    return self.xs.span()
fn mk(c str) -> ^H:
    return ^H{xs: {c.repeat(30), c.repeat(20)}}
type W:
    d &Dyn[Fst]
fn f(w W, h2 ^H):
    for w.d.items() |x|:
        h2.xs = {'zz'}
        print(x)
h := mk('a')
f(W{d: &h.*}, h)

--cytest: panic
--panic: Cannot change `h2.xs` while a call or a loop up the stack borrows `h.*`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():15:9 f:
--        h2.xs = {'zz'}
--        ^
--@MainPath():18:1 main:
--f(W{d: &h.*}, h)
--^
