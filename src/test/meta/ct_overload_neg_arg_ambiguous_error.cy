-- At compile time, `-y` is ambiguous where `y` is, as at runtime (N-282).
fn p(a float) -> int:
    return 1
fn p(a ?int) -> int:
    return 2

fn w() -> int:
    y := 5
    return p(-y)

const W = w()

fn main():
    print(W)

--cytest: error
--CompileError: The call is ambiguous: both `fn p(float) -> int` and `fn p(?int) -> int` match, and neither is more specific. Write `p(float(-y))` or `p(?int(-y))`.
--
--@MainPath():9:12:
--    return p(-y)
--           ^~~~~
--@MainPath():11:11:
--const W = w()
--          ^~~
--
