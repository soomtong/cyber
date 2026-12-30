-- A case payload with `@deinit` and no `@send` owns a resource and cannot be sent.
type Res:
    name str

fn (&Res) @deinit():
    pass

type Got enum:
    case res Res
    case none

fn use_it(g Got) -> int:
    return 0

_ = spawn use_it(Got.none)

--cytest: error
--CompileError: Expected sendable: `Got`. `spawn` copies its arguments and its result to the other thread, which takes values without references, `str`, and slices, `Array`s, `Map`s, options, choices, boxes and structs of those. A `NoCopy` struct or choice, or one with `@deinit`, needs a method `@send(dst Thread) -> Self`. A trait object `^Dyn[T]` and a closure cannot be sent.
--
--core:8207:9:
--        meta.error('Expected sendable: `' + type.name(T) + '`. `spawn` copies its arguments and its result to the ' +
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@check_sendable[Got]` here:
--core:8184:9:
--        @check_sendable(param.type)
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@send_args[<FuncSig>]` here:
--core:8193:20:
--    thread_args := @send_args(thread, &args)
--                   ^~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@spawn[<FuncSig>]` here:
--@MainPath():15:5:
--_ = spawn use_it(Got.none)
--    ^~~~~~~~~~~~~~~~~~~~~~
--
