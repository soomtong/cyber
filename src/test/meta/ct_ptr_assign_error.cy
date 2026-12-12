fn poke() -> int:
    p := as[Ptr[int]] none
    p.* = 3
    return 1

const A = poke()

--cytest: error
--CompileError: Cannot dereference `Ptr[int]` at compile time.
--
--@MainPath():3:5:
--    p.* = 3
--    ^~~
--@MainPath():6:11:
--const A = poke()
--          ^~~~~~
--
