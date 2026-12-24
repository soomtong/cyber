borrow := foo(&123)

fn foo(scope a &int) -> scope &int:
    return a

--cytest: error
--CompileError: Cannot assign to local `borrow` a value that has a shorter lifetime.
--
--@MainPath():1:11:
--borrow := foo(&123)
--          ^~~~~~~~~
--