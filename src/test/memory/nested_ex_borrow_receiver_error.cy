type V:
    n int

fn (&V) add(k int) -> int:
    return self.n + k

fn reset(v &&V) -> int:
    v.n = 5
    return 3

v := V{n: 1}
print(v.add(reset(&&v)))

--cytest: error
--CompileError: Cannot borrow `v` exclusively while the receiver `v` is still borrowed in this expression, because that borrow would see the change. Assign the inner call to a local first.
--
--@MainPath():12:19:
--print(v.add(reset(&&v)))
--                  ^~~
--
