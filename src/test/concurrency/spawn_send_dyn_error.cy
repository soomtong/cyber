-- The type of the object behind a trait object is known only at runtime, so `spawn` cannot pick its `@send`.
type Shape trait:
    fn area() -> int

type Sq:
    with Shape
    s int

fn (&Sq) area() -> int:
    return self.s

fn g(x ^Dyn[Shape]) -> int:
    return x.area()

sq := ^Sq{s: 2}
_ = spawn g(sq)

--cytest: error
--CompileError: Expected sendable: `^Dyn[Shape]`. `spawn` copies its arguments and its result to the other thread, which takes values without references, `str`, and slices, `Array`s, `Map`s, options, choices, boxes and structs of those. A `NoCopy` struct or choice, or one with `@deinit`, needs a method `@send(dst Thread) -> Self`. A trait object `^Dyn[T]` and a closure cannot be sent.
--
--core:8344:9:
--        meta.error('Expected sendable: `' + type.name(T) + '`. `spawn` copies its arguments and its result to the ' +
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@check_sendable[^Dyn[Shape]]` here:
--core:8304:9:
--        @check_sendable(param.type)
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@send_args[<FuncSig>]` here:
--core:8330:20:
--    thread_args := @send_args(thread, &args)
--                   ^~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@spawn[<FuncSig>]` here:
--@MainPath():16:5:
--_ = spawn g(sq)
--    ^~~~~~~~~~~
--
