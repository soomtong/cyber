type Shape enum:
    case circle float
    case empty

var s Shape = .square(1.0)

--cytest: error
--CompileError: `Shape` has no case or function `square`.
--
--@MainPath():5:15:
--var s Shape = .square(1.0)
--              ^~~~~~~
--