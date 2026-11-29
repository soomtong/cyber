type Peek enum:
    case some &int
    case none

fn peek() -> Peek:
    x := 41
    return Peek.some(&x)

--cytest: error
--CompileError: Returning a borrow container requires a `scope` modifier.
--
--@MainPath():5:14:
--fn peek() -> Peek:
--             ^~~~
--
