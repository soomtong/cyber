-- N-316: at run time `-g32() * 1000000000` for an `int` parameter widens `g32()` first (-3000000000); a compile-time
-- call evaluates it as `i32` and ends with 'Integer overflow.'.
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
