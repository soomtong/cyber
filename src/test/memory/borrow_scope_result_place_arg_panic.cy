-- A place under what a `scope` call returns, passed to a call (`h(&t.fit().ns[0])`, also a field or a span of it),
-- marks the lists that the call lends while the call runs (N-346).
global gr [][]It = {}
type It:
    v  int
    ns []int
type P:
    rows [][]It
fn h(r &int):
    gr[0] = {}
    print(r.*)
fn hi(r &It):
    gr[0] = {}
    print(r.v)
fn hsp(r [&]int):
    gr[0] = {}
    print(r[0])
fn (scope &P) fit() -> scope &It:
    return &self.rows[0][0]
fn idi(scope r &It) -> scope &It:
    return r
fn main():
    rs := [][]It{{It{v: 7, ns: {8}}}}
    gr = rs
    t := P{rows: rs}
    h(&t.fit().ns[0])

--cytest: panic
--panic: Cannot change `gr[0]` while a call or a loop up the stack borrows `t.fit().ns[0]`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():10:5 h:
--    gr[0] = {}
--    ^
--@MainPath():26:5 main:
--    h(&t.fit().ns[0])
--    ^
--@MainPath(): main
