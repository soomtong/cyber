fn count(n int) -> int:
    if n == 0:
        return 0
    return 1 + count(n - 1)

const N = count(100)

--cytest: error
--CompileError: Inline eval: The calls are nested too deep. The limit is 100 calls, and fewer when the bodies are large.
--
--@MainPath():4:16:
--    return 1 + count(n - 1)
--               ^~~~~~~~~~~~
--@MainPath():6:11:
--const N = count(100)
--          ^~~~~~~~~~
--
