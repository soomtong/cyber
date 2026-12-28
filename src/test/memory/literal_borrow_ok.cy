-- A literal that the `switch` or the loop reads holds a borrow, and nothing changes the place while the case or the loop
-- runs (N-175).
global gr [][]int = {}
type V enum:
    case r &int
    case n int
type HP:
    s [&]int
type X enum:
    case r &&int
    case n int
type H:
    xs []int
fn (scope &&H) firstm() -> scope &&int:
    return &&self.xs[0]
fn pickm(scope h &&H) -> scope &&int:
    return &&h.xs[0]
global gh ^H = ^H{xs: {7, 8}}
fn g(h ^H, rs [][]int):
    switch V.r(&h.xs[0]):
        case .r |r|:
            print(r.*)
        else: pass
    gh.xs = {9}
    switch V.n(3):
        case .n |n|:
            gh.xs = {4}
            print(n)
        else: pass
    for HP{s: h.xs.span()}.s |x|:
        rs[0] = {}
        print(x)
    gr[0] = {5}
    print(rs[0][0])
rs := [][]int{}
rs.append({1, 2})
gr = rs
g(gh, rs)
-- An exclusive `scope` call in the literal marks its receiver itself and is not marked again.
fn ex(h ^H):
    switch X.r(h.*.firstm()):
        case .r |r|:
            r.* = 5
            print(r.*)
        else: pass
    switch X.r(pickm(&&h.*)):
        case .r |r|:
            r.* = 6
            print(r.*)
        else: pass
ex(gh)

--cytest: pass
