fn first[T Any](xs []T) -> T:
    return xs[0]

print(first([]int{3, 1}))

--cytest: error
--CompileError: `first` is a function template, so a call does not infer its template parameters. Give them, `first[int](...)`, or declare them in the parameter types with `%`, `fn first(x %T)`.
--
--@MainPath():4:7:
--print(first([]int{3, 1}))
--      ^~~~~
--
