-- A `RefChild` points into the object of its box. A copy of the box would leave the pointer behind in the other heap.
type P:
    v int

fn mk() -> RefChild[P, int]:
    p := ^P{v: 1}
    return RefChild[P, int]{parent: p, ptr: as *p.v}

_ = spawn mk()

--cytest: error
--CompileError: Expected sendable: `RefChild[P, int]`. `spawn` copies its arguments and its result to the other thread, which takes values without references, `str`, and slices, `Array`s, `Map`s, options, choices, boxes and structs of those. A `NoCopy` struct or choice, or one with `@deinit`, needs a method `@send(dst Thread) -> Self`. A trait object `^Dyn[T]` and a closure cannot be sent.
--
--core:8207:9:
--        meta.error('Expected sendable: `' + type.name(T) + '`. `spawn` copies its arguments and its result to the ' +
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@check_sendable[RefChild[P, int]]` here:
--core:8189:5:
--    @check_sendable(Sig.ret())
--    ^~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@spawn[<FuncSig>]` here:
--@MainPath():9:5:
--_ = spawn mk()
--    ^~~~~~~~~~
--
