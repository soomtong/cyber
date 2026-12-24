b := foo()

fn foo(scope a &int, scope b &int) -> scope &int:
    return a

--cytest: error
--CompileError: Only one parameter can have the `scope` modifier.
--
--@MainPath():3:28:
--fn foo(scope a &int, scope b &int) -> scope &int:
--                           ^
--