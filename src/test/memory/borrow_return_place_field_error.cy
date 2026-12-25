-- A `scope` function can not return a borrow of a place in one of its locals, also when the local borrows from the
-- `scope` parameter.
type W:
    x int
    q &int

fn mk(scope p &int) -> scope &int:
    w := W{x: 42, q: p}
    return &w.x

y := 5
r := mk(&y)
print(r.*)

--cytest: error
--CompileError: The returned borrow must point to what the `scope` parameter `p` borrows.
--
--@MainPath():9:5:
--    return &w.x
--    ^~~~~~~~~~~
--
