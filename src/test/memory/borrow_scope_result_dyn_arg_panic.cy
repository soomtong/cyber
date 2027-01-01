-- A `scope` result converted to a trait object inside a literal or a case (`VD{d: t.e0c()}` for `d &Dyn[Show]`) marks
-- the lists that the call is lent while the call that takes it runs. A method that returns an element of a list it is
-- lent as `&Dyn[Show]` (`d0`) can be passed and kept (N-353, review).
type It:
    ns []int
type Show trait:
    fn peek() -> int
type E:
    with Show
    items []It
type H:
    es []E
type VD:
    d &Dyn[Show]
global ge []E = {}
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3}}
fn (&E) peek() -> int:
    return self.items[0].ns[0]
fn (scope &H) e0c() -> scope &E:
    return &self.es[0]
fn (scope &H) d0() -> scope &Dyn[Show]:
    return &self.es[0]
fn hd(d &Dyn[Show]):
    print(d.peek())
fn hvd(v VD):
    ge[0] = E{items: {}}
    print(v.d.peek())
fn main():
    var t H = H{es: {E{items: {mk(1), mk(2)}}, E{items: {mk(3)}}}}
    ge = t.es
    hd(t.d0())
    r := t.d0()
    print(r.peek())
    hvd(VD{d: t.e0c()})

--cytest: panic
--panic: Cannot change `ge[0]` while a call or a loop up the stack borrows `VD{d: t.e0c()}`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():27:5 hvd:
--    ge[0] = E{items: {}}
--    ^
--@MainPath():35:5 main:
--    hvd(VD{d: t.e0c()})
--    ^
--@MainPath(): main
