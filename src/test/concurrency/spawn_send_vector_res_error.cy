-- A vector is sent element by element, so a vector of a type that cannot be sent is refused at `spawn`.
type Res:
    fd int

fn (&Res) @deinit():
    pass

fn f(xs [2]Res) -> int:
    return 0

_ = spawn f([_]Res{Res{fd: 1}, Res{fd: 2}})

--cytest: error
--CompileError: Expected sendable: `[2]Res`. `spawn` copies its arguments and its result to the other thread, which takes values without references, `str`, and slices, `Array`s, `Map`s, vectors, options, choices, boxes and structs of those. A `NoCopy` struct or choice, or one with `@deinit`, needs a method `@send(dst Thread) -> Self`.
--
--core:8560:9:
--        meta.error('Expected sendable: `' + type.name(T) + '`. `spawn` copies its arguments and its result to the ' +
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@check_sendable[[2]Res]` here:
--core:8520:9:
--        @check_sendable(param.type)
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@send_args[<FuncSig>]` here:
--core:8546:20:
--    thread_args := @send_args(thread, &args)
--                   ^~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@spawn[<FuncSig>]` here:
--@MainPath():11:5:
--_ = spawn f([_]Res{Res{fd: 1}, Res{fd: 2}})
--    ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
