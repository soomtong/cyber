-- An element of a vector in a constant is a part of the copy.
type E:
    n int

fn (&&E) incr():
    self.n += 1

const V = [2]E{E{n: 1}, E{n: 2}}

V[0].incr()

--cytest: error
--CompileError: Cannot exclusively borrow a part of the constant `V`, which is copied at each use. Declare it with `global` to change it.
--
--@MainPath():10:1:
--V[0].incr()
--^~~~
--