type Number enum:
    case one void
    case two void

switch Number.one:
    case .one:
        pass
    case .one:
        pass

--cytest: error
--CompileError: This case is already handled.
--
--@MainPath():8:10:
--    case .one:
--         ^~~~
--