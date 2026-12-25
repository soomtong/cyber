-- N-96: a panic in a cancel pad (`@deinit`) of an inlined body: the trace names the inlined callee and its caller.
type R:
    with NoCopy
    id int
fn (&&R) @deinit():
    panic('deinit %{self.id}')
fn inner(n int) -> int:
    r := R{id: n}
    suspend
    return r.id
fn outer() -> int:
    return inner(7) + 1
fn run():
    _ = outer()
f := fiber run()
_ = f.resume()
_ = f.cancel()
