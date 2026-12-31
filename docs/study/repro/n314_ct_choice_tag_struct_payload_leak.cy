-- N-314: `meta.choice_tag` of a choice whose payload is a struct, called in a compile-time function, leaks one block
-- ('leaked ... len: 64' in Debug).
use meta
type S:
    a int
    b int
    c int
    d int
    e int
type Tag enum:
    case a int
    case b S
fn tb() -> Tag:
    return Tag.b({a: 1, b: 2, c: 3, d: 4, e: 5})
fn f() -> int:
    t := meta.choice_tag(tb())
    return 1
const A = f()
print(A)
