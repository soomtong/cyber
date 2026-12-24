b := foo()

fn foo(a &int) -> scope &int:
    return a

--cytest: error
--CompileError: A function with a `scope` return type needs a `scope` parameter.
--
--@MainPath():3:25:
--fn foo(a &int) -> scope &int:
--                        ^~~~
--