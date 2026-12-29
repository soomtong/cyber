-- The steps of a call argument of an overloaded compile-time call count once, also when the candidate that evaluated
-- it does not match (N-274): three calls of 400000 steps are over the limit.
fn spin(k int) -> int:
    s := 0
    for 0..k:
        s += 1
    return s

fn foo(a int) -> int:
    return a
fn foo(a float) -> int:
    return 0

const A = foo(spin(400000))
const B = foo(spin(400000))
const C = foo(spin(400000))
print(A + B + C)

--cytest: error
--CompileError: Compile-time evaluation takes too many steps. A compile can take at most 1000000 loop iterations and calls at compile time. Move the work to run time.
--
--@MainPath():5:5:
--    for 0..k:
--    ^~~~~~~~~
--@MainPath():16:15:
--const C = foo(spin(400000))
--              ^~~~~~~~~~~~
--
