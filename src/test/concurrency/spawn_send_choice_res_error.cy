-- A choice is sent case by case, so a case of a type that cannot be sent cannot be sent.
type Res:
    with NoCopy
    fd int

fn (&Res) @deinit():
    pass

type Tree enum:
    case leaf int
    case node ^Tree
    case res Res

fn mk() -> Tree:
    return .leaf(1)

_ = spawn mk()

--cytest: error
--CompileError: Expected sendable: `Tree`. `spawn` copies its arguments and its result to the other thread, which takes values without references, `str`, and slices, `Array`s, `Map`s, vectors, options, choices, boxes and structs of those. A `NoCopy` struct or choice, or one with `@deinit`, needs a method `@send(dst Thread) -> Self`.
--
--core:8551:9:
--        meta.error('Expected sendable: `' + type.name(T) + '`. `spawn` copies its arguments and its result to the ' +
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@check_sendable[Tree]` here:
--core:8533:5:
--    @check_sendable(Sig.ret())
--    ^~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@spawn[<FuncSig>]` here:
--@MainPath():17:5:
--_ = spawn mk()
--    ^~~~~~~~~~
--
