c := 123
b := foo(&c)

fn foo(scope c &int) -> scope &int:
    a := 123
    return &a

--cytest: error
--CompileError: The returned borrow must point to what the `scope` parameter `c` borrows.
--
--@MainPath():6:5:
--    return &a
--    ^~~~~~~~~
--