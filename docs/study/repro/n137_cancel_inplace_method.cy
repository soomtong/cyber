-- N-137: an in-place (`&&self`) method on a field of a global suspends (here in the `@deinit` of a removed
-- element) and the fiber is cancelled: the field stays empty (the taken value is not put back on the cancel path).
type K:
    with NoCopy
    v int
fn (&&K) @deinit():
    if self.v == 1:
        suspend
type Root:
    b Array[K]
global R Root = Root{b: {}}
R.b << K{v: 3}
R.b << K{v: 1}
R.b << K{v: 2}
fn run():
    _ = R.b.remove(1)
f := fiber run()
_ = f.resume()
print('suspended: %{R.b.len()}')
_ = f.cancel()
print('cancelled: %{R.b.len()}')   -- expected 2 (or 3)
