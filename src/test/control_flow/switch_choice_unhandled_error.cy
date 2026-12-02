type Number enum:
    case one void
    case two void

switch Number.one:
    case .one:
        pass

--cytest: error
--CompileError: The `switch` on `Number` does not handle `.two`. Add a `case` for each, or an `else`.
--
--@MainPath():5:1:
--switch Number.one:
--^~~~~~~~~~~~~~~~~~
--