-- N-152: the same call picks another overload in a `const` than at run time.
fn g(x float) -> int: return 2
fn g(x int) -> int: return 1
const A = g(7 / 2)
print(A)            -- 1
print(g(7 / 2))     -- 2
