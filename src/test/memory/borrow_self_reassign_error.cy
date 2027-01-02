-- A borrow local given a value out of its own borrow (`r = idi(r)`) still borrows what it did, so the list cannot
-- change while it lives (N-370). The owner was dropped before.
fn idi(scope e &int) -> scope &int:
    return e

fn main():
    xs := []int{1, 2}
    var r &int = &xs[0]
    r = idi(r)
    xs = {}
    print(r.*)

--cytest: error
--CompileError: This needs exclusive access to `xs`, but another borrow of it is alive.
--
--@MainPath():10:5:
--    xs = {}
--    ^~~~~~~
--
