generator fn count(n int) -> int:
    x := n
    p := &x
    yield p.*
    x = 100
    yield p.*

--cytest: error
--CompileError: `x` is borrowed across a `yield`. A generator moves its variables while it waits, so a borrow of one can not be used after `yield`. Borrow it again after the `yield`, or keep the value in a `^T`.
--
--@MainPath():4:5:
--    yield p.*
--    ^~~~~~~~~
--
