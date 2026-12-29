-- A local passed to a `sink` parameter of a lambda moves into it, as for a declared function (N-265).
type R:
    n int
fn (&R) @deinit():
    pass

fn run():
    f := fn(sink r R) -> int:
        return r.n
    a := R{n: 1}
    _ = f(a)
    print(a.n)
run()

--cytest: error
--CompileError: `a` was moved at 11:11. Borrow it with `&a` or clone it to use it here.
--
--@MainPath():12:11:
--    print(a.n)
--          ^
--
