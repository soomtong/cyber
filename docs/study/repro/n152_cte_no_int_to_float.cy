-- N-152: the return of an `int` as `float` compiles at run time and is an error in a `const`.
fn half(n int) -> float: return n / 2
print(half(7))
const H = half(7)   -- CompileError: Expected type `float`. Found `int`.
print(H)
