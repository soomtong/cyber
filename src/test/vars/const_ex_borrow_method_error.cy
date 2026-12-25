-- A constant is copied at each use: a `&&` method would change the copy.
type P:
    x int

const C = P{x: 1}

fn (&&P) inc():
    self.x += 1

C.inc()

--cytest: error
--CompileError: Cannot exclusively borrow the constant `C`, which is copied at each use. Declare it with `global` to change it.
--
--@MainPath():10:1:
--C.inc()
--^
--