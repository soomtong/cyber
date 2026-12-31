-- N-315: `meta.log` of a struct in a compile-time function ends with an internal error of the code generator.
use meta
type S:
    a int
fn mks() -> S:
    return {a: 1}
fn f() -> int:
    meta.log(mks())
    return 1
const A = f()
print(A)
