-- A closure for an inferred alias of a function type: the hint names the parameter as written, not the body of the alias.
type MapFn[A Any, B Any] = fn(A) -> B
fn m(x %T, f MapFn[T, %U]) -> U:
    return f(x)
k := ^1
print(m(1, |x| x + k.*))

--cytest: error
--CompileError: Expected a function for `fn(A) -> B`. Found `Func[fn(int) -> int]`. The lambda captures `k`, so it is a closure, which `MapFn[T, %U]` can not hold. Declare the parameter as `&OpaqueFunc[MapFn[T, %U]]`.
--
--@MainPath():6:12:
--print(m(1, |x| x + k.*))
--           ^~~~~~~~~~~
--
