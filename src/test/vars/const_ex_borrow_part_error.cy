type P:
    x int

type Q:
    p P

const D = Q{p: P{x: 1}}

fn (&&P) inc():
    self.x += 1

D.p.inc()

--cytest: error
--CompileError: Cannot exclusively borrow a part of the constant `D`, which is copied at each use. Declare it with `global` to change it.
--
--@MainPath():12:1:
--D.p.inc()
--^~~
--