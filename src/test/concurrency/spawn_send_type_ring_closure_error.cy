-- A closure deep in a ring of four records is still found: the ring does not make the check stop early.
type A:
    bs []B
type B:
    cs []C
type C:
    ds []D
type D:
    xs []A
    f  Func[fn() -> int]

fn mk() -> A:
    return A{bs: {}}

_ = spawn mk()

--cytest: error
--CompileError: Expected sendable: `A`. `spawn` copies its arguments and its result to the other thread, which takes values without references, `str`, and slices, `Array`s, `Map`s, options, choices, boxes and structs of those. A `NoCopy` struct or choice, or one with `@deinit`, needs a method `@send(dst Thread) -> Self`. A trait object `^Dyn[T]` and a closure cannot be sent.
--
--core:8209:9:
--        meta.error('Expected sendable: `' + type.name(T) + '`. `spawn` copies its arguments and its result to the ' +
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@check_sendable[A]` here:
--core:8182:5:
--    @check_sendable(Sig.ret())
--    ^~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@spawn[<FuncSig>]` here:
--@MainPath():15:5:
--_ = spawn mk()
--    ^~~~~~~~~~
--
