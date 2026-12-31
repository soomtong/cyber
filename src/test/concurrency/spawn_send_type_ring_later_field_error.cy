-- A type that comes back through a ring is taken as sendable there, but its own check still looks at its later fields:
-- the `^void` after the ring is found.
type A:
    bs Array[B]
    h  ?^void

type B:
    as_list Array[A]

fn mk() -> B:
    return B{as_list: {}}

_ = spawn mk()

--cytest: error
--CompileError: Expected sendable: `B`. `spawn` copies its arguments and its result to the other thread, which takes values without references, `str`, and slices, `Array`s, `Map`s, vectors, options, choices, boxes and structs of those. A `NoCopy` struct or choice, or one with `@deinit`, needs a method `@send(dst Thread) -> Self`.
--
--core:8527:9:
--        meta.error('Expected sendable: `' + type.name(T) + '`. `spawn` copies its arguments and its result to the ' +
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@check_sendable[B]` here:
--core:8509:5:
--    @check_sendable(Sig.ret())
--    ^~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@spawn[<FuncSig>]` here:
--@MainPath():13:5:
--_ = spawn mk()
--    ^~~~~~~~~~
--
