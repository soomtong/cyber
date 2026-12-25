-- A copy that is read out of a container can not be returned past a local that the container borrows.
type H:
    a &int
    b &int

fn pick(scope p &int) -> scope &int:
    y := 5
    h := H{a: p, b: &y}
    return h.b

x := 1
print(pick(&x).*)

--cytest: error
--CompileError: The returned borrow must point to what the `scope` parameter `p` borrows.
--
--@MainPath():9:5:
--    return h.b
--    ^~~~~~~~~~
--
