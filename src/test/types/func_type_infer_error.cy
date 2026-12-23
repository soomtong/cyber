fn call(f Func[%F]) -> int:
    return 1

k := 3
print(call(|v| v + k))

--cytest: error
--CompileError: `Func` takes a function type, and it can not be inferred as a whole here. Write its form, such as `Func[fn(%A) -> %B]`.
--
--@MainPath():1:11:
--fn call(f Func[%F]) -> int:
--          ^~~~~~~~
--@MainPath():5:7:
--print(call(|v| v + k))
--      ^~~~~~~~~~~~~~~
--
