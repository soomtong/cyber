-- `-x` is ambiguous where `x` is (N-282): it took the first overload.
fn p(a float) -> int:
    return 1
fn p(a ?int) -> int:
    return 2

fn main():
    x := 5
    print(p(-x))

--cytest: error
--CompileError: The call is ambiguous: both `fn p(float) -> int` and `fn p(?int) -> int` match, and neither is more specific. Write `p(float(-x))` or `p(?int(-x))`.
--
--@MainPath():9:11:
--    print(p(-x))
--          ^~~~~
--
