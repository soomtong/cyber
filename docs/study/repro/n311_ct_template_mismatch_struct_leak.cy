-- N-311: an inferring template candidate takes a large struct argument, then fails at the next argument; one block leaks.
type S:
    a int
    b int
    c int
    d int
    e int
fn mks() -> S:
    return {a: 1, b: 2, c: 3, d: 4, e: 5}
fn ab() -> str:
    return 'a' + 'b'
fn v(a %T, b int) -> int:
    return 5
fn v(a %T, b str) -> int:
    return 6
const A = v(mks(), ab())
print(A)
