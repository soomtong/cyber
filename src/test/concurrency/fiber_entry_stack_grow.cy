use test

-- The entry frame of a fiber is the root frame of the fiber's own stack. A frame larger than the new stack grows it at
-- the entry (N-100): the arguments and a pointer local of the frame move with the stack. Before, the VM crashed with
-- 'attempt to use null value'.
type Big:
    a [100]int
    n int

fn mk(n int) -> Big:
    b := Big{a: undef, n: n}
    for 0..100 |i|:
        b.a[i] = i
    return b

global got int = 0

fn entry(x int, b Big, o ?int):
    p := *x
    suspend
    got = p.* + b.n + b.a[99] + (o ?else 0)

fn main():
    f := fiber entry(1, mk(20), 300)
    _ = f.resume()
    test.eq(got, 0)
    _ = f.resume()
    test.eq(got, 420)

    -- An entry that never started is cancelled at the end.
    g := fiber entry(1, mk(2), none)
    _ = g

--cytest: pass
