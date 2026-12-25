type P:
    x int

fn bump(p &&P) -> int:
    p.* = P{x: p.x + 1}
    return p.x

const K = P{x: 7}

-- A constant is copied at each use: an exclusive borrow of it would change a copy.
const A = bump(&&K)

--cytest: error
--CompileError: Cannot exclusively borrow the constant `K`, which is copied at each use. Declare it with `global` to change it.
--
--@MainPath():11:18:
--const A = bump(&&K)
--                 ^
--
