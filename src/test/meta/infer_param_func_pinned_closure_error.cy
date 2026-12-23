-- A pinned closure for a `Func[fn(T) -> %U]` parameter: the hint keeps the template parameters.
fn m(x %T, f Func[fn(T) -> %U]) -> U:
    return f(x)
a := 1
b := &a
print(m(1, |x| x + b.*))

--cytest: error
--CompileError: Expected type `Func[fn(int) -> int]`. Found `OpaqueFunc[fn(int) -> int]`. The lambda captures the borrow `b`, so it is a pinned closure, which `Func[fn(int) -> int]` can not hold. Declare the parameter as `&OpaqueFunc[fn(T) -> %U]`.
--
--@MainPath():6:12:
--print(m(1, |x| x + b.*))
--           ^~~~~~~~~~~
--
