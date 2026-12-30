-- A compile-time call that is nested too deeply does not leak its `EvalStr` argument (N-276).
fn r(x EvalStr) -> int:
    return r(x + 'a')
fn r(x int) -> int:
    return 2

const A = r('ab')

fn main():
    print(A)

--cytest: error
--CompileError: The calls at compile time are nested too deeply. The limit is 100 calls, and fewer when the bodies are large.
--
--@MainPath():3:12:
--    return r(x + 'a')
--           ^~~~~~~~~~
--@MainPath():7:11:
--const A = r('ab')
--          ^~~~~~~
--
