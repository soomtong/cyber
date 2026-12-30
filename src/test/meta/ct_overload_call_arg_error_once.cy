-- An error in a call argument of an overloaded compile-time call stops the call: the argument is not evaluated again
-- for the other candidates, which took time exponential in the depth of the calls (N-274).
fn foo(a float) -> int:
    return 0
fn foo(a int) -> int:
    return a + 1

fn rec(d int) -> int:
    if d == 0:
        return 1 / d
    return foo(rec(d - 1))

const A = rec(24)
print(A)

--cytest: error
--CompileError: Division by zero.
--
--@MainPath():10:16:
--        return 1 / d
--               ^~~~~
--@MainPath():11:16:
--    return foo(rec(d - 1))
--               ^~~~~~~~~~
--@MainPath():13:11:
--const A = rec(24)
--          ^~~~~~~
--
