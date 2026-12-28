-- A managed slice six structs down is marked for a `scope` call too (N-174).
global gr [][]int = {}
type A:
    rows [][]int
type B:
    a A
type C:
    b B
type D:
    c C
type E:
    d D
type F:
    e E
fn (scope &F) fst() -> scope &int:
    return &self.e.d.c.b.a.rows[0][1]
fn f(rs [][]int):
    t := F{e: E{d: D{c: C{b: B{a: A{rows: rs}}}}}}
    r := t.fst()
    gr[0] = {}
    print(r.*)
rs := [][]int{}
rs.append({1, 2})
gr = rs
f(rs)

--cytest: panic
--panic: Cannot change `gr[0]` while a local borrows `t`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():20:5 f:
--    gr[0] = {}
--    ^
--@MainPath():25:1 main:
--f(rs)
--^
