type E error:
    case a

type E error:
    case b

--cytest: error
--CompileError: `E` has already been declared as a `type`.
--
--@MainPath():4:1:
--type E error:
--^~~~~~~~~~~~~
--First declared at:
--@MainPath():1:1:
--type E error:
--^~~~~~~~~~~~~
--
