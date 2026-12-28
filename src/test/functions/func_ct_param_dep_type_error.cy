-- A compile-time parameter whose type depends on another one is checked at the call, when the type is known (N-189).
fn h(%T type, %V T) -> int:
    return 1

print(h(int, 3))
print(h(str, 'a'))

--cytest: error
--CompileError: Unsupported compile-time parameter type `str`. A compile-time parameter can be a type, an integer, a `bool`, an enum, or an `EvalStr`.
--
--@MainPath():2:18:
--fn h(%T type, %V T) -> int:
--                 ^
--@MainPath():6:7:
--print(h(str, 'a'))
--      ^~~~~~~~~~~
--
