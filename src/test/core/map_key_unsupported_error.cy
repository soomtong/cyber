type F:
    f fn(int) -> int

m := Map[F, int]{}

--cytest: error
--CompileError: `fn(int) -> int` can not be a `Map` key. A key is a `str`, a number, a `bool`, a `symbol`, an `error`, an enum, a reference or a struct of those. Consider `HashMap` with your own hash function.
--
--core:4161:17:
--                meta.error(why + keys + fix)
--                ^~~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `AutoHash[fn(int) -> int]` here:
--core:4143:49:
--                        h = splitmix64_hash(h ~ AutoHash[field.type](meta.access(key, field.name)))
--                                                ^~~~~~~~~~~~~~~~~~~~
--While specializing `AutoHash[F]` here:
--core:3163:24:
--    base HashMap[K, V, AutoHash[K], AutoEq[K]]
--                       ^~~~~~~~~~~
--While specializing `Map[F, int]` here:
--@MainPath():4:6:
--m := Map[F, int]{}
--     ^~~~~~~~~~~
--
