-- A map copies its values, so it needs a `Copyable` value type: a type with a `@deinit` needs a `@copy` (N-260).
type R:
    n int
fn (&R) @deinit():
    pass

m := Map[str, R]{}

--cytest: error
--CompileError: Expected `R` to implement `Copyable`. `R` has a `@deinit` and no `@copy`: give it a `@copy`.
--
--@MainPath():7:17:
--m := Map[str, R]{}
--                ^~
--
