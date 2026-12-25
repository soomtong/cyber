-- docs/agent-guide.md: a `NoCopy` element of an `Array` can not be copied out.
type R struct:
    with NoCopy
    id int

a := Array[R]{R{id: 1}}
x := a[0]

--cytest: error
--CompileError: Cannot copy `R`: the type implements `NoCopy`.
--
--@MainPath():7:6:
--x := a[0]
--     ^~~~
--
