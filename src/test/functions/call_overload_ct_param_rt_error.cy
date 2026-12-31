-- An argument that the template parameter cannot take goes to the next overload, which reports the error in it.
fn g(%T type, x T) -> int:
    return 1
fn g(a str, b ?int) -> int:
    return 2

g(nope, 4)

--cytest: error
--CompileError: Undeclared variable `nope`.
--
--@MainPath():7:3:
--g(nope, 4)
--  ^~~~
--
