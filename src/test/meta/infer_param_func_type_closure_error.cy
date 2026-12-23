-- A closure is not a function pointer.
fn map(items []%T, f fn(T) -> %U) -> []U:
    out := []U{}
    for items |it|:
        out += f(it)
    return out

k := ^1
print(map([]int{1, 2}, |x| x + k.*))

--cytest: error
--CompileError: Expected a function for `fn(T) -> %U`. Found `Func[fn(int) -> int]`. The lambda captures `k`, so it is a closure, which `fn(T) -> %U` can not hold. Declare the parameter as `&OpaqueFunc[fn(T) -> %U]`.
--
--@MainPath():9:24:
--print(map([]int{1, 2}, |x| x + k.*))
--                       ^~~~~~~~~~~
--