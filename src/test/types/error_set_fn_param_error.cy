type A error:
    case X

type B error:
    case Y

type AB = A || B

fn take(r AB!int) -> int:
    return r !else 0

-- A parameter is invariant: a function that takes `AB!int` does not stand for one that takes `A!int`.
var f fn(A!int) -> int = take

--cytest: error
--CompileError: Expected type `fn(A!int) -> int`, found `fn(AB!int) -> int`.
--
--@MainPath():13:26:
--var f fn(A!int) -> int = take
--                         ^~~~
--