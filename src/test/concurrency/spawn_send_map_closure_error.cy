-- A `Map` is sent entry by entry, so a map of closures is refused at `spawn`, before any `@send` runs.
fn mk() -> Map[str, Func[fn() -> int]]:
    return {}

_ = spawn mk()

--cytest: error
--CompileError: Expected sendable: `Map[str, Func[fn() -> int]]`. `spawn` copies its arguments and its result to the other thread, which takes values without references, `str`, and slices, `Array`s, `Map`s, options, choices, boxes and structs of those. A `NoCopy` struct or choice, or one with `@deinit`, needs a method `@send(dst Thread) -> Self`. A trait object `^Dyn[T]` and a closure cannot be sent.
--
--core:8207:9:
--        meta.error('Expected sendable: `' + type.name(T) + '`. `spawn` copies its arguments and its result to the ' +
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@check_sendable[Map[str, Func[fn() -> int]]]` here:
--core:8189:5:
--    @check_sendable(Sig.ret())
--    ^~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@spawn[<FuncSig>]` here:
--@MainPath():5:5:
--_ = spawn mk()
--    ^~~~~~~~~~
--
