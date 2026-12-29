-- A part of a temporary that owns memory, also reached through a field or the payload of a choice, is not a place
-- (N-261).
type R:
    n int
fn (&R) @deinit():
    pass
fn mkR(n int) -> R:
    return R{n: n}
type C enum:
    case one R
    case two int
fn mkC() -> C:
    return C.one(mkR(1))

mkC().!one.n = 3

--cytest: error
--CompileError: Cannot assign to a field of a temporary value. Assign the value to a variable first.
--
--@MainPath():15:1:
--mkC().!one.n = 3
--^~~~~~~~~~
--
