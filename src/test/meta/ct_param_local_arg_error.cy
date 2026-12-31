-- A local in the argument of a compile-time parameter has no value when the code compiles (N-313).
fn kn(%N int, a int) -> int:
    return N + a
fn main():
    n := 0
    print(kn(n + 3, 1))

--cytest: error
--CompileError: `n` is a local, so its value is not known at compile time.
--
--@MainPath():6:14:
--    print(kn(n + 3, 1))
--             ^
--
