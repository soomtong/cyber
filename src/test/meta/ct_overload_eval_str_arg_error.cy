-- The body fails after it took the `EvalStr` argument of an overloaded call (N-276).
fn k(x EvalStr) -> int:
    return x[5]
fn k(x int) -> int:
    return 2

const A = k('ab')

fn main():
    print(A)

--cytest: error
--CompileError: Out of bounds.
--
--@MainPath():3:12:
--    return x[5]
--           ^~~~
--@MainPath():7:11:
--const A = k('ab')
--          ^~~~~~~
--
