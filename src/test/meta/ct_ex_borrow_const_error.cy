type P:
    x int

fn (&&P) bump() -> int:
    self.* = P{x: self.x + 1}
    return self.x

const K = P{x: 7}

-- A constant is copied at each use, also in a `const` initializer.
const A = K.bump()

--cytest: error
--CompileError: Cannot exclusively borrow the constant `K`, which is copied at each use. Declare it with `global` to change it.
--
--@MainPath():11:11:
--const A = K.bump()
--          ^
--
