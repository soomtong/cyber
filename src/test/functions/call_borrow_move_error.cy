-- A borrow argument is alive inside the call, so a later argument can not move what it borrows.
type H:
    m Map[str, int]
fn two(x &Map[str, int], y Map[str, int]):
    print(x.size())
h := H{m=Map[str, int]{a=1}}
two(&h.m, move h.m)

--cytest: error
--CompileError: Cannot move `h.m` in a call that also borrows it: the borrow is alive until the call returns. Clone it, or make the call without the borrow.
--
--@MainPath():7:16:
--two(&h.m, move h.m)
--               ^~~
--
