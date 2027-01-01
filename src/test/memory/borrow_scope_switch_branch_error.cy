-- A `switch` over a branch expression keeps the `scope` calls of its branches (`if (k == 0) d.ch() else ...`), so a
-- function that can return a borrow into a list inside an element is refused there too (N-332).
type It:
    ns []int
type D:
    cube [][]It
type Ch enum:
    case a &It
    case b int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn (scope &D) ch() -> scope Ch:
    return Ch.a(&self.cube[0][0])
fn main():
    d := D{cube: {{mk(1)}}}
    k := 0
    switch (if (k == 0) d.ch() else Ch.b(1)):
        case .a |it|:
            print(it.ns[0])
        else:
            print(0)

--cytest: error
--CompileError: `d.ch()` can borrow into a list inside an element of a list or a vector that `ch` is lent, which the call does not mark, so the borrow cannot be checked while a local or a loop keeps it. Keep that inner list in a local first.
--
--@MainPath():17:25:
--    switch (if (k == 0) d.ch() else Ch.b(1)):
--                        ^~~~~~
--
