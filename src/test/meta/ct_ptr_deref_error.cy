fn peek() -> int:
    p := as[Ptr[int]] 4096
    return (p + 1).*

const A = peek()

--cytest: error
--CompileError: Cannot dereference `Ptr[int]` at compile time.
--
--@MainPath():3:12:
--    return (p + 1).*
--           ^~~~~~~~~
--@MainPath():5:11:
--const A = peek()
--          ^~~~~~
--
