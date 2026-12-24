type Number enum:
    case one void
    case two void

switch Number.one:
    case .one:
        pass
    case .two:
        pass
    else:
        pass

--cytest: error
--CompileError: The `switch` already handles all cases. Remove the `else`.
--
--@MainPath():10:5:
--    else:
--    ^~~~~
--