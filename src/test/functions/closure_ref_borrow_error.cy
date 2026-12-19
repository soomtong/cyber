fn rdpp(p &^int) -> int:
    return p.*.*

fn addr() -> int:
    n := ^10
    f := fn() -> int:
        return rdpp(&n)
    return f()
print(addr())

--cytest: error
--CompileError: Cannot borrow `n` itself in the lambda: it is the lambda's own copy of the reference. Borrow what it points to (`&n.*`), or copy it into a local first (`m := n`, then `&m`).
--
--@MainPath():7:21:
--        return rdpp(&n)
--                    ^~
--
