-- A function in a list is a function value too (N-169).
type E:
    xs []str
fn go(scope d ^E) -> scope [&]str: return d.xs.span()
fn first(scope xs &[]str) -> scope &str: return &xs[0]
l := []str{'a'}
fs := {first}
print(fs[0](&l).*)

--cytest: error
--CompileError: A call of a function value cannot return a borrow, because the result is not tied to an argument. Call the function by its name.
--
--@MainPath():8:7:
--print(fs[0](&l).*)
--      ^~~~~~~~~
--
