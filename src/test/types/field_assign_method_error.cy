type P:
    gamma int

fn (&P) total() -> int:
    return self.gamma

p := P{gamma: 1}
p.total = 3

--cytest: error
--CompileError: Type `P` does not have a field named `total`. `total` is a method.
--
--@MainPath():8:3:
--p.total = 3
--  ^~~~~
--
