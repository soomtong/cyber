-- A field of a literal can not move what an earlier field borrows.
type V:
    r &Map[str, int]
    o Map[str, int]
m := Map[str, int]{a: 1}
v := V{r: &m, o: move m}

--cytest: error
--CompileError: Cannot move `m`: `m` is borrowed earlier in the same call or expression, and the borrow is alive until it ends. Clone it, or move it in a statement of its own.
--
--@MainPath():6:23:
--v := V{r: &m, o: move m}
--                      ^
--
