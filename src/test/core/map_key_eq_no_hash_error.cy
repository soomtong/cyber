type P:
    a int

fn (&P) `==`(o &P) -> bool:
    return self.a == o.a

m := Map[P, int]{}

--cytest: error
--CompileError: `P` declares `==` but not `hash`, so two equal keys could hash apart. Declare `fn (&P) hash() -> int` too.
--
--core:4007:21:
--                    meta.error(why + fix)
--                    ^~~~~~~~~~~~~~~~~~~~~
--While specializing `AutoHash[P]` here:
--core:3077:24:
--    base HashMap[K, V, AutoHash[K], AutoEq[K]]
--                       ^~~~~~~~~~~
--While specializing `Map[P, int]` here:
--@MainPath():7:6:
--m := Map[P, int]{}
--     ^~~~~~~~~~~
--
