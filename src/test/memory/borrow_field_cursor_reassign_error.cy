-- A cursor in a field of a local that walks behind the references it reaches (`h.cur = &h.cur.next.?.*`) is an
-- error with its own advice (N-364 review).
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
type H:
    cur &N
    n int
fn main():
    r := ^mkp(1)
    h := H{cur: &r.*, n: 1}
    h.cur = &h.cur.next.?.*
    r.next = none
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    junk3 := ^mkn(8888)
    print(h.cur.ns[0])

--cytest: error
--CompileError: `h` is set to a borrow of a place behind a reference that it reaches itself, so the place cannot be checked after the statement. Take the borrow into another local first.
--
--@MainPath():20:13:
--    h.cur = &h.cur.next.?.*
--            ^~~~~~~~~~~~~~~
--
