-- A `Map` is sent entry by entry, so a map of boxes is refused at `spawn`, before any `@send` runs.
type Node:
    v int

fn mk() -> Map[str, ^Node]:
    return {}

_ = spawn mk()

--cytest: error
--CompileError: Expected sendable: `Map[str, ^Node]`. `spawn` copies its arguments and its result to the other thread, which takes values without references, `str`, and slices, `Array`s, `Map`s, options, choices and structs of those. A `NoCopy` struct or choice, or one with `@deinit`, needs a method `@send(dst Thread) -> Self`; a box `^T` cannot be sent yet.
--
--core:8050:9:
--        meta.error('Expected sendable: `' + type.name(T) + '`. `spawn` copies its arguments and its result to the ' +
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@check_sendable[Map[str, ^Node]]` here:
--core:8025:5:
--    @check_sendable(Sig.ret())
--    ^~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@spawn[<FuncSig>]` here:
--@MainPath():8:5:
--_ = spawn mk()
--    ^~~~~~~~~~
--
