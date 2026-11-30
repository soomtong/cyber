use json

fn kind(src str) -> str:
    _ = json.parse(src) !else |err|:
        if err == error.MissingField:
            return 'missing'
        return 'other'
    return 'ok'

--cytest: error
--CompileError: `error.MissingField` is not in the error set `json.ParseError`, so the comparison is always false. Its names are `Syntax` and `Unicode`.
--
--@MainPath():5:19:
--        if err == error.MissingField:
--                  ^~~~~~~~~~~~~~~~~~
--
