-- HOLE (pre-existing, N-346 fix misses it): two builtins on a place under a scope result. `tempCallUnder` returns
-- the builtin `.span()` call, `scopeCalleeOf` is null for it, and markScopeResultLists returns. Expected the panic of
-- `hsp(t.fit().ns.span())`. Same: `h(&t.fit().ns.span()[0])`, `.span().span()`, `hspi(t.row().span()[0..])`.
global gr [][]It = {}
global gsk []int = {}
type It:
    v  int
    ns []int
type P:
    rows [][]It
fn h(r &int):
    gr[0] = {}
    gsk = {91, 92, 93}
    print(r.*)
fn hi(r &It):
    gr[0] = {}
    gsk = {91, 92, 93}
    print(r.v)
fn hsp(r [&]int):
    gr[0] = {}
    gsk = {91, 92, 93}
    print(r[0])
fn hspi(r [&]It):
    gr[0] = {}
    gsk = {91, 92, 93}
    print(r[0].v)
fn (scope &P) fit() -> scope &It:
    return &self.rows[0][0]
fn (scope &P) row() -> scope &[]It:
    return &self.rows[0]
fn (scope &P) rsp() -> scope [&]It:
    return self.rows[0].span()
fn idi(scope r &It) -> scope &It:
    return r
fn ids(scope r [&]int) -> scope [&]int:
    return r
fn mkp() -> P:
    rs := [][]It{{It{v: 7, ns: {8, 9, 10}}, It{v: 17, ns: {18}}}}
    gr = rs
    return P{rows: rs}
fn main():
    t := mkp()
    hsp(t.fit().ns.span()[1..])
