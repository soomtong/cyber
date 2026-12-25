-- A value that is copied out of a span does not keep the borrow of the span (N-170).
type H:
    with NoCopy
    xs []int
type Db:
    with NoCopy
    ids []int
fn (&&Db) @deinit(): self.ids = {}
type P:
    p &int
    k int
fn pick(scope h ^H) -> scope P:
    d := ^Db{ids: {1, 2}}
    s := d.ids.span()
    q := &d.ids[0]
    if s[0] == 9: return P{p: &h.xs[0], k: q.*}
    return P{p: &h.xs[2], k: s[1]}
h := ^H{xs: {5, 6, 7}}
x := 5
best := P{p: &x, k: 0}
last := 0
if x == 5:
    s := h.xs.span()
    best = P{p: &x, k: s[1]}
    last = s[2]
h.xs.append(8)
print(best.k)
print(last)
r := pick(h)
print(r.p.* + r.k)

--cytest: pass
--6
--7
--9
