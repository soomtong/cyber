-- N-258: `s.spawn` with a `NoCopy` argument that has `@deinit` (`net.Conn` too) fails to compile:
-- 'Cannot copy `D`: the type implements `NoCopy`.' A plain `spawn` takes it.
type D:
    with NoCopy
    n int
fn (&D) @deinit():
    pass
fn (&D) @send(dst Thread) -> D:
    return D{n: self.n}
fn take(d D) -> int:
    return d.n
fn run(d D) -> !void:
    scope |s|:
        f := s.spawn(take, {move d})
        print(f.await())
run(D{n: 4})!
