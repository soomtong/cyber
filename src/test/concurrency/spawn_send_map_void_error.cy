-- A `Map` is sent entry by entry, so a map of a type that cannot be sent (`^void`, the handle of an object whose type
-- is not known) is refused at `spawn`, before any `@send` runs.
fn mk() -> Map[str, ^void]:
    return {}

_ = spawn mk()

--cytest: error
--CompileError: Expected sendable: `Map[str, ^void]`. `spawn` copies its arguments and its result to the other thread, which takes values without references, `str`, and slices, `Array`s, `Map`s, vectors, options, choices, boxes and structs of those. A `NoCopy` struct or choice, or one with `@deinit`, needs a method `@send(dst Thread) -> Self`.
--
--core:8527:9:
--        meta.error('Expected sendable: `' + type.name(T) + '`. `spawn` copies its arguments and its result to the ' +
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@check_sendable[Map[str, ^void]]` here:
--core:8509:5:
--    @check_sendable(Sig.ret())
--    ^~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@spawn[<FuncSig>]` here:
--@MainPath():6:5:
--_ = spawn mk()
--    ^~~~~~~~~~
--
