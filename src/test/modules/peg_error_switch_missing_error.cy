use peg

fn kind(p peg.Peg, s str) -> str:
    _ = p.parse(s) !else |err|:
        switch err:
            case error.NoMatch:
                return 'no match'
            case error.TooDeep:
                return 'too deep'
    return 'ok'

--cytest: error
--CompileError: The `switch` on the error set `peg.ParseError` does not handle `error.TooBig`. Add a `case` for each, or an `else`.
--
--@MainPath():5:9:
--        switch err:
--        ^~~~~~~~~~~
--
