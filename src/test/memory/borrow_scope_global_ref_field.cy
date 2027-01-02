use t 'test'

-- A local can keep what a `scope` call lent a global reference returns when the function returns no borrow into the
-- elements of a list it holds (`cnt(gp)` returns `&t.n`), even though `P` has a list of lists (N-352).
type P:
    n int
    rows [][]int
    s str

global gp ^P = ^P{n: 1, rows: {{1, 2}}, s: 'ab%{1}'}

fn cnt(scope t &P) -> scope &int:
    return &t.n

fn name(scope t &P) -> scope &str:
    return &t.s

c := cnt(gp)
t.eq(c.*, 1)
s := name(gp)
t.eq(s.*, 'ab1')
gp.rows[0] = {}
t.eq(gp.rows[0].len(), 0)

--cytest: pass
