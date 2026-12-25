-- A function value given to a generic function (N-169).
type E:
    xs []str
fn go(scope d ^E) -> scope [&]str: return d.xs.span()
fn first(scope xs &[]str) -> scope &str: return &xs[0]
fn ap(f %F, d ^E) -> str: return f(d)[0]
print(ap(go, ^E{xs: {'a'}}))

--cytest: error
--CompileError: A call of a function value cannot return a borrow container, because the result is not tied to an argument. Call the function by its name.
--
--@MainPath():6:34:
--fn ap(f %F, d ^E) -> str: return f(d)[0]
--                                 ^~~~
--While specializing `ap[fn(scope ^E) -> scope [&]str]` here:
--@MainPath():7:7:
--print(ap(go, ^E{xs: {'a'}}))
--      ^~~~~~~~~~~~~~~~~~~~~
--
