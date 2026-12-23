-- N-136: the argument of an in-place call is a call that returns a borrow and replaces the receiver's reference.
type N:
    xs []int = {}
fn mk() -> ^N:
    return ^N{}
global R ^N = mk()
fn viewx(scope b &[]int) -> scope [&]int:
    R = mk()
    return b.span()
loc := []int{1, 2, 3}
R.xs.append(viewx(&loc))
print(R.xs.len())   -- 3 if the value went to the new object, 0 if it went to the old one
