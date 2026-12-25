type S:
    x int
    y int

fn (&&S) set():
    self.* = S{x: 1, y: 2}

fn poke() -> int:
    p := as[Ptr[S]] 4096
    p.set()
    return 1

const A = poke()

--cytest: error
--CompileError: Cannot dereference `Ptr[S]` at compile time.
--
--@MainPath():10:5:
--    p.set()
--    ^
--@MainPath():13:11:
--const A = poke()
--          ^~~~~~
--
