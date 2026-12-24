type E[T Any] error:
    case X

--cytest: error
--ParseError: An error set cannot have template parameters. It only lists names.
--
--@MainPath():1:15:
--type E[T Any] error:
--              ^
--
