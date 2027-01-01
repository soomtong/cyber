use t 'test'

-- Later fields of a literal after a branch that borrows into the elements of a list can call builtin functions that
-- run no code of the program and change no list: a copy of a `str`, a list literal, `ys.len()`, a concatenation and a
-- string template (N-362 review).
type It:
    ns []int

fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2}}

type VN:
    r &int
    n int

type VL:
    r &int
    ns []int
    s str

fn gvn(v VN) -> int:
    return v.r.* + v.n

fn gvl(v VL) -> str:
    return '%{v.r.* + v.ns[0]} %{v.s}'

xs := []It{mk(1), mk(2)}
ys := []int{1, 2}
d := 5
k := 1
name := 'abc'
t.eq(gvn(VN{r: if (k == 1) &xs[0].ns[0] else &d, n: ys.len()}), 3)
t.eq(gvl(VL{r: if (k == 1) &xs[0].ns[0] else &d, ns: {1, 2}, s: name}), '2 abc')
t.eq(gvl(VL{r: if (k == 2) &xs[0].ns[0] else &d, ns: {3}, s: name + 'x'}), '8 abcx')
t.eq(gvl(VL{r: if (k == 1) &xs[1].ns[1] else &d, ns: {0}, s: 'n=%{k}'}), '3 n=1')

--cytest: pass
