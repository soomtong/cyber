-- A choice is sent case by case, so a case with a closure cannot be sent.
type Tree enum:
    case leaf int
    case node ^Tree
    case lazy Func[fn() -> int]

fn mk() -> Tree:
    return .leaf(1)

_ = spawn mk()

--cytest: error
--CompileError: Expected sendable: `Tree`. `spawn` copies its arguments and its result to the other thread, which takes values without references, `str`, and slices, `Array`s, `Map`s, options, choices, boxes and structs of those. A `NoCopy` struct or choice, or one with `@deinit`, needs a method `@send(dst Thread) -> Self`. A trait object `^Dyn[T]` and a closure cannot be sent.
--
--core:8207:9:
--        meta.error('Expected sendable: `' + type.name(T) + '`. `spawn` copies its arguments and its result to the ' +
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@check_sendable[Tree]` here:
--core:8189:5:
--    @check_sendable(Sig.ret())
--    ^~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@spawn[<FuncSig>]` here:
--@MainPath():10:5:
--_ = spawn mk()
--    ^~~~~~~~~~
--
