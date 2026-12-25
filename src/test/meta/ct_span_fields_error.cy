-- The fields of a span can be written, so a compile-time index reads only the elements of a span literal: the
-- length here is not the size of `n`.
fn peek() -> int:
    n := 5
    var xs [&]int = {base: &n, length: 100000}
    return xs[99999]

const A = peek()

--cytest: error
--CompileError: A span can be indexed at compile time only when it views the elements of a span literal.
--
--@MainPath():6:15:
--    return xs[99999]
--              ^~~~~
--@MainPath():8:11:
--const A = peek()
--          ^~~~~~
--
