-- A temporary of a type with a `@deinit` is held in a hidden local until the statement ends, but it is still not a place:
-- the write would be destructed with it (N-261).
type R:
    n int
fn (&R) @deinit():
    pass
fn mkR(n int) -> R:
    return R{n: n}

mkR(1).n = 4

--cytest: error
--CompileError: Cannot assign to a field of a temporary value. Assign the value to a variable first.
--
--@MainPath():10:1:
--mkR(1).n = 4
--^~~~~~
--
