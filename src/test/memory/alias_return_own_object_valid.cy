-- The marks of what a function borrows from its own objects end with those objects: only the marks of the returned borrow
-- last to the end of the `return` (N-170).
type H:
    with NoCopy
    xs []int
type Db:
    with NoCopy
    ids []int
fn (&&Db) @deinit(): print('bye')
fn (scope &Db) first() -> scope &int: return &self.ids[0]
type M:
    with NoCopy
    xs []int
type A:
    n int
fn (&&A) @deinit():
    m := ^M{xs: {}}
    m.xs = {1, 2, 3}
fn call(scope h ^H) -> scope &int:
    d := ^Db{ids: {1, 2}}
    return &h.xs[d.first().*]
fn loop(scope h ^H) -> scope &int:
    d := ^Db{ids: {1, 2}}
    for d.ids |x|:
        if h.xs[x] == 7: return &h.xs[x]
    return &h.xs[0]
fn kept(scope h ^H) -> scope &int:
    d := ^Db{ids: {1, 2}}
    q := &d.ids[1]
    return &h.xs[q.*]
fn reuse(scope h ^H) -> scope &int:
    a := ^A{n: 1}
    k := ^M{xs: {1, 2}}
    q := &k.xs[1]
    return &h.xs[q.*]
h := ^H{xs: {5, 6, 7}}
print(call(h).*)
print(loop(h).*)
print(kept(h).*)
print(reuse(h).*)
h.xs = {}
print(h.xs.len())

--cytest: pass
--bye
--6
--bye
--7
--bye
--7
--7
--0
