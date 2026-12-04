-- `#[view]` borrows `m` for the first parameter, so the second can not move it.
#[view]
fn two(x %T, y Map[str, int]):
    print(x)
m := Map[str, int]{a=1}
two(m, move m)

--cytest: error
--CompileError: Cannot move `m` in a call that also borrows it: the borrow is alive until the call returns. Clone it, or make the call without the borrow.
--
--@MainPath():6:13:
--two(m, move m)
--            ^
--
