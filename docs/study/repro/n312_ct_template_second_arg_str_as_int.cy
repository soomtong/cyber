-- N-312: at compile time `v(S{name: 'x'}, 'y')` takes `fn v(a %T, b int)` and gives 5; expected 6.
type S:
    name str
fn v(a %T, b int) -> int:
    return 5
fn v(a %T, b str) -> int:
    return 6
const A = v(S{name: 'x'}, 'y')
print(A)
