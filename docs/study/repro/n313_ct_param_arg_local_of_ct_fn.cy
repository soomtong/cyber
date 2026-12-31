-- N-313: an argument of a `%N int` parameter does not find a local of the compile-time function that makes the call.
fn bump(n &&int) -> int:
    n.* += 1
    return n.*
fn kn(%N int, a int) -> int:
    return N + a
fn kn(%N int, a str) -> int:
    return N
fn w() -> int:
    n := 0
    return kn(bump(&&n) * 0 + 3, 1)
const W = w()
print(W)   -- expected 4, got 'Cannot find the symbol `n`.'
