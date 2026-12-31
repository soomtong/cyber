-- An error that the evaluation of the argument runs into outside of it is reported, not taken as a mismatch of the
-- candidate. The template instance would otherwise stay failed without its error.
type Bad[T Any]:
    v Nope
fn mk(%T type) -> int:
    b := Bad[T]{v: 1}
    return 1
fn g(%N int, x int) -> int:
    return 1
fn g(a int, b ?int) -> int:
    return 3
g(mk(int), 3)

--cytest: error
--CompileError: Cannot find the symbol `Nope`.
--
--@MainPath():4:7:
--    v Nope
--      ^~~~
--@MainPath():6:10:
--    b := Bad[T]{v: 1}
--         ^~~~~~
--@MainPath():12:3:
--g(mk(int), 3)
--  ^~~~~~~
--
