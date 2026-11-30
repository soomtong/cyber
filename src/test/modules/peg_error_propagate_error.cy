use peg

-- `parse` can also fail with `NoMatch` and `TooDeep`, which `peg.Error` does not have.
fn first(grammar str, s str) -> peg.Error!str:
    return peg.compile(grammar)!.parse(s)!.text

--cytest: error
--CompileError: `!` would return `error.NoMatch` and `error.TooDeep` from a function that returns `peg.Error!str`, and the error set `peg.Error` does not have them. Declare the function with a union that has them, such as `(peg.Error || peg.ParseError)!str`, or map them to names of `peg.Error` with `!else |err|`.
--
--@MainPath():5:12:
--    return peg.compile(grammar)!.parse(s)!.text
--           ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
