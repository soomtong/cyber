-- A `NoCopy` choice without `@send` owns a resource and cannot be sent.
type Owned enum:
    with NoCopy
    case name str
    case none

fn mk() -> Owned:
    return .name('a')

_ = spawn mk()

--cytest: error
--CompileError: Expected sendable: `Owned`. `spawn` copies its arguments and its result to the other thread, which takes values without references, `str`, and slices, `Array`s, `Map`s, options, choices, boxes and structs of those. A `NoCopy` struct or choice, or one with `@deinit`, needs a method `@send(dst Thread) -> Self`. A trait object `^Dyn[T]` and a closure cannot be sent.
--
--core:8207:9:
--        meta.error('Expected sendable: `' + type.name(T) + '`. `spawn` copies its arguments and its result to the ' +
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@check_sendable[Owned]` here:
--core:8189:5:
--    @check_sendable(Sig.ret())
--    ^~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@spawn[<FuncSig>]` here:
--@MainPath():10:5:
--_ = spawn mk()
--    ^~~~~~~~~~
--
