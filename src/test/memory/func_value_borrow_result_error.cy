-- The result of a function value is not tied to an argument, so it can not be a borrow (N-169).
type E:
    xs []str
fn go(scope d ^E) -> scope [&]str: return d.xs.span()
fn first(scope xs &[]str) -> scope &str: return &xs[0]
d := ^E{xs: {'a'}}
g := go
for g(d) |x|: print(x)

--cytest: error
--CompileError: A call of a function value cannot return a borrow container, because the result is not tied to an argument. Call the function by its name.
--
--@MainPath():8:5:
--for g(d) |x|: print(x)
--    ^~~~
--
