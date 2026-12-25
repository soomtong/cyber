use t 'test'

-- Arguments or a result larger than the first stack of the new thread (511 slots). They were copied past its end.
type Big:
    a [3000]int
    n int

fn mk(n int) -> Big:
    b := Big{a: undef, n: n}
    for 0..3000 |i|:
        b.a[i] = i
    return b

fn sum(b Big, k int) -> int:
    return b.n + b.a[2999] + k

fn make(k int) -> Big:
    return mk(k)

t.eq(spawn sum(mk(4), 5).await(), 3008)
r := spawn make(5).await()
t.eq(r.n + r.a[2999], 3004)

--cytest: pass
