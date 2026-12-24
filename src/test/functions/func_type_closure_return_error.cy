-- A returned closure needs a `Func` return type.
fn make(n int) -> fn(int) -> int:
    return |x| x + n

--cytest: error
--CompileError: Expected type `fn(int) -> int`, found `Func[fn(int) -> int]`. The lambda captures `n`, so it is a closure, which `fn(int) -> int` cannot hold. Use the type `Func[fn(int) -> int]` to hold it.
--
--@MainPath():3:12:
--    return |x| x + n
--           ^~~~~~~~~
--
