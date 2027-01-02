-- A span local given a part of itself (`s = s[0..1]`) still borrows the list (N-370).
fn main():
    xs := []int{1, 2}
    var s [&]int = xs.span()
    s = s[0..1]
    xs = {}
    print(s[0])

--cytest: error
--CompileError: This needs exclusive access to `xs`, but another borrow of it is alive.
--
--@MainPath():6:5:
--    xs = {}
--    ^~~~~~~
--
