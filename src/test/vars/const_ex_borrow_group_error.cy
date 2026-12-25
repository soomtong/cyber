type P:
    x int

const C = P{x: 1}

fn bump(p &&P):
    p.x += 1

bump(&&(C))

--cytest: error
--CompileError: Cannot exclusively borrow the constant `C`, which is copied at each use. Declare it with `global` to change it.
--
--@MainPath():9:8:
--bump(&&(C))
--       ^~~
--