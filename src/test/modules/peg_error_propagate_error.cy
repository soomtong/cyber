use peg

-- `parse` can also fail with `NoMatch` and `TooDeep`, which `peg.Error` does not have.
fn first(grammar str, s str) -> peg.Error!str:
    return peg.compile(grammar)!.parse(s)!.text

--cytest: error
--CompileError: `!` would return `error.NoMatch` and `error.TooDeep` from a function that returns `Error!str`, and the error set `Error` does not have them. Add them to `Error`, or handle the error here with `!else` or `try`.
--
--@MainPath():5:12:
--    return peg.compile(grammar)!.parse(s)!.text
--           ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
