-- An `Array` is sent element by element, so a list of a type that cannot be sent is refused at `spawn`, before any
-- `@send` runs.
type Res:
    with NoCopy
    fd int

fn (&Res) @deinit():
    pass

fn mk() -> Array[Res]:
    return {}

_ = spawn mk()

--cytest: error
--CompileError: Expected sendable: `Array[Res]`. `spawn` copies its arguments and its result to the other thread, which takes values without references, `str`, and slices, `Array`s, `Map`s, vectors, options, choices, boxes and structs of those. A `NoCopy` struct or choice, or one with `@deinit`, needs a method `@send(dst Thread) -> Self`.
--
--core:8536:9:
--        meta.error('Expected sendable: `' + type.name(T) + '`. `spawn` copies its arguments and its result to the ' +
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@check_sendable[Array[Res]]` here:
--core:8518:5:
--    @check_sendable(Sig.ret())
--    ^~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@spawn[<FuncSig>]` here:
--@MainPath():13:5:
--_ = spawn mk()
--    ^~~~~~~~~~
--
