-- N-250: a fiber cancelled in a user `@index_addr` whose index is computed by a call leaks the right side.
global live int = 0
type R:
    n int
fn (&R) @deinit():
    live -= 1
fn (&R) @copy() -> R:
    live += 1
    return R{n: self.n}
fn mkR(n int) -> R:
    live += 1
    return R{n: n}
type It:
    rs []R
type Box:
    w [1]It
fn (scope &Box) @index_addr(i int) -> scope &It:
    suspend
    return &self.w[0]
fn sidx(i int) -> int:
    return i
fn work():
    b := Box{w: {It{rs: {mkR(1), mkR(2)}}}}
    b[sidx(0)].rs[1] = mkR(3)

for 1..4 |steps|:
    live = 0
    f := fiber work()
    for 0..steps:
        if f.status() != .done: _ = f.resume()
    if f.status() != .done: _ = f.cancel()
    print('steps %{steps} live %{live}')
