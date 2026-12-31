-- An argument whose evaluation at compile time fails is reported. It does not go on to the next overload, which would
-- fail at run time.
fn g(%N int, x int) -> int:
    return 1
fn g(a int, b ?int) -> int:
    return 3
const K = 0
g(10 / K, 3)

--cytest: error
--CompileError: Division by zero.
--
--@MainPath():8:3:
--g(10 / K, 3)
--  ^~~~~~
--
