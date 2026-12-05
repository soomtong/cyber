-- A lambda with a block infers its result type from its `return` values. `none` has no type of its own.
fn map(items []%T, f fn(T) -> %U) -> []U:
    out := []U{}
    for items |it|:
        out += f(it)
    return out

print(map([]int{1, 2}, |x|)):
    return none

--cytest: error
--CompileError: Can not infer the result type of the lambda: its `return` values (`none`, `{...}`, `.name`) need a target type. Declare the types of the lambda (`fn(x T) -> U:`).
--
--@MainPath():8:24:
--print(map([]int{1, 2}, |x|)):
--                       ^~~
--
