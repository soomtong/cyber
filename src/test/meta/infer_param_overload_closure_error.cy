-- A closure for overloads that only take a function pointer, where the closest one infers template parameters.
fn m(x %T, f fn(T) -> %U) -> U:
    return f(x)
fn m(x str, f fn(str) -> int) -> int:
    return f(x)

k := ^1
print(m(1, |x| x + k.*))

--cytest: error
--CompileError: Expected a function for `fn(T) -> %U`. Found `Func[fn(int) -> int]`. The lambda captures `k`, so it is a closure, which `fn(T) -> %U` can not hold. Declare the parameter as `&OpaqueFunc[fn(T) -> %U]`.
--
--@MainPath():8:12:
--print(m(1, |x| x + k.*))
--           ^~~~~~~~~~~
--
