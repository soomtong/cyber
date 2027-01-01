-- A result of a `scope` call in a list inside an element of a list that the call lends (`&self.ms[0].es[0].items[0]`),
-- passed straight to a call, is refused as a local that keeps it is: the call marks only the lists it is lent (N-353).
type It:
    v str
type E:
    items []It
type M:
    es []E
type H:
    ms []M
global ge []M = {}
fn (scope &H) g() -> scope &It:
    return &self.ms[0].es[0].items[0]
fn show(r &It):
    ge[0].es[0].items = {}
    print(r.v)
fn main():
    ms := []M{M{es: {E{items: {It{v: 'abc' + str(5)}, It{v: 'x'}}}}}}
    ge = ms
    t := H{ms: ms}
    show(t.g())

--cytest: error
--CompileError: `t.g()` can borrow into a list inside an element of a list or a vector that `g` is lent, which the call does not mark, so the borrow cannot be checked while the call that takes it runs. Keep that inner list in a local first.
--
--@MainPath():21:10:
--    show(t.g())
--         ^~~~~
--
