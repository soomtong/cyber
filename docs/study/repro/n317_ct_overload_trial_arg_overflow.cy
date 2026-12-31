-- N-317: a compile-time overloaded call evaluates an argument that depends on the parameter type once for each
-- candidate. With `k(str)` first, the trial evaluates `-g32() * 1000000000` as `i32` and ends with 'Integer
-- overflow.', although the runtime rejects `k(str)` by the type and takes `k(int)` (-3000000000).
fn g32() -> i32:
    return 3
fn k(a str) -> int:
    return 2
fn k(a int) -> int:
    return a
fn w() -> int:
    return k(-g32() * 1000000000)
const W = w()
print(w())
print(W)
