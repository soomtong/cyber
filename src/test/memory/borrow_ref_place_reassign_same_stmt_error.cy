-- A statement that keeps a borrow of a place behind a reference and sets the local that the place is reached from
-- (`cur, q = &q.next.?.*, &s.*`) is an error (N-364 review).
type N:
    ns []int
    kids []N
    next ?^N
fn mkn(n int) -> N:
    return N{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}, kids: {}, next: none}
fn mkl(n int) -> N:
    return N{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}, kids: {}, next: ^mkn(n + 50)}
fn mkp(n int) -> N:
    return N{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}, kids: {mkl(n + 10), mkl(n + 20)}, next: ^mkl(n + 70)}
global gk []N = {}
fn main():
    r := ^mkp(1)
    s := ^mkp(50)
    var q &N = &r.*
    var cur &N = &s.*
    cur, q = &q.next.?.*, &s.*
    r.next = none
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    junk3 := ^mkn(8888)
    print(cur.ns[0])

--cytest: error
--CompileError: `cur` keeps a borrow of a place behind a reference that `q` reaches, which the same statement changes, so the place cannot be checked after it. Change `q` in another statement.
--
--@MainPath():19:14:
--    cur, q = &q.next.?.*, &s.*
--             ^~~~~~~~~~~
--
