type V:
    n int

fn (&V) add(k int) -> int:
    return self.n + k

type S:
    v V

fn (&&S) zap() -> int:
    self.v.n = 5
    return 3

-- `self` is an exclusive borrow that the inner call gets as it is.
fn (&&S) run() -> int:
    return self.v.add(self.zap())

s := S{v: V{n: 1}}
print(s.run())

--cytest: error
--CompileError: Cannot borrow `self` exclusively while the receiver `self.v` is still borrowed in this expression, because that borrow would see the change. Assign the inner call to a local first.
--
--@MainPath():16:23:
--    return self.v.add(self.zap())
--                      ^~~~
--
