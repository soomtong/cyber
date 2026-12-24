-- No argument before the lambda binds `T`, so the type of `x` is not known.
fn call(f fn(%T) -> int) -> int:
    return 1

print(call(|x| 1))

--cytest: error
--CompileError: Cannot infer the template parameter `T` from the lambda for `f`. The arguments before the lambda must give the type of the lambda parameter `x`. Declare the types of the lambda (`fn(x T) -> U: ...`), or declare `%T type` as its own parameter and pass the type in the call.
--
--@MainPath():5:12:
--print(call(|x| 1))
--           ^~~~~
--