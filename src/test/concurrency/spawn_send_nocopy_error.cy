type Res:
    with NoCopy
    name str

fn take(r Res) -> int:
    return 1

_ = spawn take(Res{name: 'a'})

--cytest: error
--CompileError: Expected sendable: `Res`. `spawn` copies its arguments and its result to the other thread, which takes values without references, `str`, and slices, `Array`s, `Map`s, options, choices, boxes and structs of those. A `NoCopy` struct or choice, or one with `@deinit`, needs a method `@send(dst Thread) -> Self`. A trait object `^Dyn[T]` and a closure cannot be sent.
--
--core:8344:9:
--        meta.error('Expected sendable: `' + type.name(T) + '`. `spawn` copies its arguments and its result to the ' +
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@check_sendable[Res]` here:
--core:8304:9:
--        @check_sendable(param.type)
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@send_args[<FuncSig>]` here:
--core:8330:20:
--    thread_args := @send_args(thread, &args)
--                   ^~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@spawn[<FuncSig>]` here:
--@MainPath():8:5:
--_ = spawn take(Res{name: 'a'})
--    ^~~~~~~~~~~~~~~~~~~~~~~~~~
--
