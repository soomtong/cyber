type ParseError error:
    case empty

type Token enum:
    case empty
    case word

fn next(s str) -> ParseError!Token:
    return .empty

--cytest: error
--CompileError: `.empty` is ambiguous in `ParseError!Token`: it is a name of the error set and a member of `Token`. Write `error.empty` or `Token.empty`.
--
--@MainPath():9:12:
--    return .empty
--           ^~~~~~
--
