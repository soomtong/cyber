-- A string inside an interpolation does not hide a later use of a borrow (0.5.11 review).
fn f(s str) -> str:
    return s
xs := []str{'a'.repeat(30), 'b'.repeat(30)}
r := &xs[0]
print('x')
xs = {}
print('%{f('}')}' + r.*)

--cytest: error
--CompileError: This needs exclusive access to `xs`, but another borrow of it is alive.
--
--@MainPath():7:1:
--xs = {}
--^~~~~~~
--
