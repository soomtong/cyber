fn port(s str) -> int:
    if s == '':
        return error.Empty
    return 80

print(port(''))

--cytest: error
--CompileError: Expected type `int`, found `error`.
--
--@MainPath():3:16:
--        return error.Empty
--               ^~~~~~~~~~~
--