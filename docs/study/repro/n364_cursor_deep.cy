type N:
    ns []int
    kids []N
fn mkn(n int) -> N:
    return N{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}, kids: {}}
fn mkp(n int) -> N:
    return N{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}, kids: {mkn(n + 10), mkn(n + 20)}}
fn firstn(scope xs &[]N) -> scope &N:
    return &xs[0]
fn kid(scope n &N) -> scope &N:
    return &n.kids[0]
global gk []N = {}
fn mkq(n int) -> N:
    return N{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}, kids: {mkp(n + 30), mkp(n + 40)}}
fn mkr(n int) -> N:
    return N{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}, kids: {mkq(n + 50), mkq(n + 60)}}
fn main():
    root := mkq(1)
    var cur &N = &root
    cur = &cur.kids[0].kids[0]
    print(cur.ns[0])
