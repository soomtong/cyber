-- A closure for a field of a function pointer type.
type Button:
    on_click fn(int) -> int

n := 3
b := Button{on_click: |x| x + n}

--cytest: error
--CompileError: Expected type `fn(int) -> int`, found `Func[fn(int) -> int]`. The lambda captures `n`, so it is a closure, which `fn(int) -> int` cannot hold. Use the type `Func[fn(int) -> int]` to hold it.
--
--@MainPath():6:23:
--b := Button{on_click: |x| x + n}
--                      ^~~~~~~~~
--
