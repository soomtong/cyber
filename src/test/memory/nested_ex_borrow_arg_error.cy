type V:
    n int

fn sum(a &V, k int) -> int:
    return a.n + k

fn (&&V) bump() -> int:
    self.n += 1
    return 0

v := V{n: 1}
print(sum(&v, v.bump()))

--cytest: error
--CompileError: Cannot borrow `v` exclusively while `v` is still borrowed in this expression, because that borrow would see the change. Assign the inner call to a local first.
--
--@MainPath():12:15:
--print(sum(&v, v.bump()))
--              ^
--
