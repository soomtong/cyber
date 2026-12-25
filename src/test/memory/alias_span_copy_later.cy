use t 'test'

-- A copy that runs no `@copy` of the program can come after a borrow: a reference, a list, and a struct without one.
type H:
    xs []str
global g ^H = ^H{xs: {'v%{1}'}}
type C:
    s str
fn (&C) @copy() -> C:
    return C{s: self.s}
type P:
    s str
type WR:
    c ^C
    n int
type WL:
    c []C
    n int
type WP:
    c P
    n int
fn two(a &str, n int) -> str:
    return '%{a.*}%{n}'
r := ^C{s: 'z'}
l := []C{C{s: 'z'}}
p := P{s: 'z'}
t.eq(two(&g.xs.span()[0], if (WR{c: r, n: 5}.n > 3) 1 else 2), 'v11')
t.eq(two(&g.xs.span()[0], if (WL{c: l, n: 5}.n > 3) 1 else 2), 'v11')
t.eq(two(&g.xs.span()[0], if (WP{c: p, n: 5}.n > 3) 1 else 2), 'v11')

--cytest: pass
