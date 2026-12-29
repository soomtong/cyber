use t 'test'
use net

-- `s.spawn` takes a `NoCopy` argument that has a `@deinit`, as `spawn` does. Before, it was the compile error 'Cannot
-- copy `D`: the type implements `NoCopy`.' (N-258).
type D:
    with NoCopy
    n int
    name str

fn (&D) @deinit():
    pass

fn (&D) @send(dst Thread) -> D:
    return D{n: self.n + 10, name: self.name.@send(dst)}

fn take(d D, more []int) -> str:
    return '%{d.name} %{d.n} %{more.len()}'

fn fails(d D) -> !int:
    if d.n == 11:
        return error.Eleven
    return d.n

fn run() -> !void:
    d := D{n: 4, name: 'd'}
    scope |s|:
        f := s.spawn(take, {move d, {1, 2}})
        t.eq('d 14 2', f.await())
        g := s.spawn(fails, {D{n: 2, name: 'e'}})
        t.eq(12, g.await()!)
run()!

-- An error of the function fails the scope as before.
fn run_fail() -> !void:
    scope |s|:
        _ = s.spawn(fails, {D{n: 1, name: 'f'}})
t.eq(error.Eleven, run_fail().unwrap_error())

-- A connection moves to a thread of the scope. It is closed when that thread is done, so the client sees the end.
fn answer(conn net.Conn) -> !void:
    conn.write('hi')!

fn serve_one() -> !str:
    l := net.listen('127.0.0.1', 0)!
    client := net.connect('127.0.0.1', l.port())!
    conn := l.accept()!
    scope |s|:
        _ = s.spawn(answer, {move conn})
    return str(client.read_all()!)
t.eq('hi', serve_one()!)

--cytest: pass
