fn twice(n int) -> int:
    return n * 2
fn twice(s str) -> str:
    return s + s

fn call(f fn(int) -> int, x int) -> int:
    return f(x)

print(call(&twice, 2))

--cytest: error
--CompileError: Cannot borrow the function `twice`. A function is already a value: `f := twice`.
--
--@MainPath():9:13:
--print(call(&twice, 2))
--            ^~~~~
--
