type P:
    gamma int

fn (&P) total() -> int:
    return self.gamma

p := P{gamma: 1}
pr := &p
pr.gama = 3

--cytest: error
--CompileError: Field `gama` does not exist in `P`. Did you mean `gamma`?
--
--@MainPath():9:4:
--pr.gama = 3
--   ^~~~
--
