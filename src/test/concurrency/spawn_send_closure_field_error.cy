-- A closure cannot be sent (its captured values would stay behind), so a struct with a closure field cannot either.
type Node:
    v    int
    next ?^Node
    f    Func[fn() -> int]

fn mk(k int) -> Node:
    return Node{v: 1, next: none, f: fn() -> int => k}

_ = spawn mk(1)

--cytest: error
--CompileError: Expected sendable: `Node`. `spawn` copies its arguments and its result to the other thread, which takes values without references, `str`, and slices, `Array`s, `Map`s, options, choices, boxes and structs of those. A `NoCopy` struct or choice, or one with `@deinit`, needs a method `@send(dst Thread) -> Self`. A trait object `^Dyn[T]` and a closure cannot be sent.
--
--core:8344:9:
--        meta.error('Expected sendable: `' + type.name(T) + '`. `spawn` copies its arguments and its result to the ' +
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@check_sendable[Node]` here:
--core:8326:5:
--    @check_sendable(Sig.ret())
--    ^~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `@spawn[<FuncSig>]` here:
--@MainPath():10:5:
--_ = spawn mk(1)
--    ^~~~~~~~~~~
--
