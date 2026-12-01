-- The return type that an expression lambda infers from its body is checked the same.
fn apply(f fn(int) -> %U, n int) -> U:
    return f(n)

print(apply(fn(n int) => &n, 3).*)

--cytest: error
--CompileError: A lambda can not return a borrow (`&int`). Declare a named function with a `scope` parameter and a `scope` return type.
--
--@MainPath():5:23:
--print(apply(fn(n int) => &n, 3).*)
--                      ^~~~~
--