-- A function type can not return a borrow. It also does not keep a `scope` modifier.
fn apply(f fn(scope &int) -> scope &int, p &int) -> int:
    return f(p).*

--cytest: error
--CompileError: A function type can not return a borrow. Only a named function with a `scope` parameter and a `scope` return type can.
--
--@MainPath():2:36:
--fn apply(f fn(scope &int) -> scope &int, p &int) -> int:
--                                   ^~~~
--