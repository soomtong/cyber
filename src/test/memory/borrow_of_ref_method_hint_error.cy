-- The hint names every `.*`, also the ones the call takes on its own (N-10).
type H:
    n int

fn (&&H) set(v int):
    self.n = v

h := ^H{n: 1}
c := &&h
c.set(3)

--cytest: error
--CompileError: Expected argument `&&H`, found `^H`, when calling `fn set(&&H, int) -> void`. To change the value that `c` points to, write `c.*.*.set(...)`.
--
--@MainPath():10:1:
--c.set(3)
--^
--
