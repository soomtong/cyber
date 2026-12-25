-- A borrow argument is alive inside the call, so a later argument can not move what it borrows.
type H:
    m Map[str, int]
fn two(x &Map[str, int], y Map[str, int]):
    print(x.size())
h := H{m: Map[str, int]{a: 1}}
two(&h.m, move h.m)

--cytest: error
--CompileError: Cannot move `h.m`: `h.m` is borrowed earlier in the same call or expression, and the borrow is alive until it ends. Clone it, or move it in a statement of its own.
--
--@MainPath():7:16:
--two(&h.m, move h.m)
--               ^~~
--
