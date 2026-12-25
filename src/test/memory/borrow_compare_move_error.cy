-- `==` borrows its left side, so the right side can not move it.
type P:
    name str
    m Map[str, int]
fn (&P) `==`(o &P) -> bool:
    return self.m.size() == o.m.size()
fn re(p P) -> P:
    return P{name: 'new', m: Map[str, int]{}}
p := P{name: 'old', m: Map[str, int]{}}
print(p == re(move p))

--cytest: error
--CompileError: Cannot move `p`: `p` is borrowed earlier in the same call or expression, and the borrow is alive until it ends. Clone it, or move it in a statement of its own.
--
--@MainPath():10:20:
--print(p == re(move p))
--                   ^
--
