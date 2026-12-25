-- A method as a function value (N-169).
type E:
    xs []str
fn go(scope d ^E) -> scope [&]str: return d.xs.span()
fn first(scope xs &[]str) -> scope &str: return &xs[0]
fn (scope &E) its() -> scope [&]str: return self.xs.span()
d := ^E{xs: {'a'}}
g := E.its
print(g(d)[0])

--cytest: error
--CompileError: A call of a function value cannot return a borrow container, because the result is not tied to an argument. Call the function by its name.
--
--@MainPath():9:7:
--print(g(d)[0])
--      ^~~~
--
