fn kind(n i8) -> int:
    switch n:
        case 6..1000: return 1
        else: return 2

_ = kind(50)

--cytest: error
--CompileError: The range end `1000` does not fit `i8`.
--
--@MainPath():3:17:
--        case 6..1000: return 1
--                ^~~~
--
