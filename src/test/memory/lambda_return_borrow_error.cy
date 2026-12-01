-- A lambda can not return a borrow: it pointed into its own frame (`&n`) and a call of a function value does not
-- tie its result to an argument.
f := fn(n int) -> &int:
    return &n

print(f(5).*)

--cytest: error
--CompileError: A lambda can not return a borrow (`&int`). Declare a named function with a `scope` parameter and a `scope` return type.
--
--@MainPath():3:19:
--f := fn(n int) -> &int:
--                  ^~~~
--