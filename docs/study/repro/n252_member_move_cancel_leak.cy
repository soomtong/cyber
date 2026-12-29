-- N-252: a member moved into a call argument (`move w.a`) leaked when a fiber was cancelled in a later argument: only
-- `d 2` was printed for `c0`.
type R:
    n int
fn (&R) @deinit():
    print('d %{self.n}')
type W:
    a R
    b R
fn sidx(i int) -> int:
    suspend
    return i
fn outer(r R, i int) -> int:
    return r.n + i
fn c0():
    w := W{a: R{n: 1}, b: R{n: 2}}
    _ = outer(move w.a, sidx(1))
fn c3():
    q := R{n: 9}
    _ = outer(move q, sidx(1))
f := fiber c0()
_ = f.resume()
print(f.cancel())
g := fiber c3()
_ = g.resume()
print(g.cancel())
