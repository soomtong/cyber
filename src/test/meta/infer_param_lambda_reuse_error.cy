-- The function type declares `T` in a parameter and uses it again. The lambda is typed before `T` is bound.
fn twice(f fn(%T) -> T, x T) -> T:
    return f(f(x))

print(twice(|x| x * 2, 3))

--cytest: error
--CompileError: Cannot infer the template parameter `T` from the lambda for `f`. The arguments before the lambda must give the type of the lambda parameter `x`. Declare the types of the lambda (`fn(x T) -> U: ...`), or declare `%T type` as its own parameter and pass the type in the call.
--
--@MainPath():5:13:
--print(twice(|x| x * 2, 3))
--            ^~~~~~~~~
--