-- Next to a call argument of an overloaded compile-time call, an argument that does not match is reported with its
-- own type (N-274).
fn f2(a int, b float) -> int:
    return 1
fn f2(a int, b bool) -> int:
    return 2
fn n3() -> int:
    return 3

const A = f2(n3(), 'x')
print(A)

--cytest: error
--CompileError: Expected argument `float`, found `EvalStr`, when calling `fn f2(int, float) -> int`.
--
--@MainPath():10:20:
--const A = f2(n3(), 'x')
--                   ^~~
--
