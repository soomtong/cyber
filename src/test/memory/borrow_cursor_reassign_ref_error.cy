-- A borrow cursor that walks behind the references it reaches (`cur = &cur.next.?.*`) is an error: the mark would read
-- the place through the new value of `cur` (N-364 review).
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
    var cur &N = &r.*
    cur = &cur.next.?.*
    r.next = none
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    junk3 := ^mkn(8888)
    print(cur.ns[0])

--cytest: error
--CompileError: `cur` is set to a borrow of a place behind a reference that it reaches itself, so the place cannot be checked after the statement. Keep the cursor as a reference (`^T`).
--
--@MainPath():17:11:
--    cur = &cur.next.?.*
--          ^~~~~~~~~~~~~
--
