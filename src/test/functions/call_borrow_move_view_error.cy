-- `#[view]` borrows `m` for the first parameter, so the second can not move it.
#[view]
fn two(x %T, y Map[str, int]):
    print(x)
m := Map[str, int]{a: 1}
two(m, move m)

--cytest: error
--CompileError: Cannot move `m`: `m` is borrowed earlier in the same call or expression, and the borrow is alive until it ends. Clone it, or move it in a statement of its own.
--
--@MainPath():6:13:
--two(m, move m)
--            ^
--
