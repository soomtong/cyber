-- A `scope` method that borrows into a list behind a borrow in an option field (`&self.q.?.rows[0][1]`) gives a
-- result that a local cannot keep (N-365).
global gr [][]int = {}
type Q:
    rows [][]int
type T:
    q ?&Q
fn (scope &T) fst() -> scope &int:
    return &self.q.?.rows[0][1]
fn f(rs [][]int):
    qq := Q{rows: rs}
    t := T{q: &qq}
    r := t.fst()
    gr[0] = {}
    print(r.*)
rs := [][]int{}
rs.append({1, 2})
gr = rs
f(rs)

--cytest: error
--CompileError: `t.fst()` can borrow into a list behind a borrow that an option or a case holds in what it is lent, which the call does not mark, so the borrow cannot be checked while a local or a loop keeps it. Keep that borrow in a local first.
--
--@MainPath():13:10:
--    r := t.fst()
--         ^~~~~~~
--
