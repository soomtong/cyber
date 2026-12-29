-- N-261: assigning into a field of a temporary whose type has `@deinit` (or managed fields) compiles and does nothing.
-- A plain struct gives 'Cannot assign to a field of a temporary value. Assign the value to a variable first.'
type R:
    n int
fn (&R) @deinit():
    pass
fn mkR(n int) -> R:
    return R{n: n}
type W:
    a R
fn f():
    w := W{a: mkR(1)}
    (move w.a).n = 3
    mkR(1).n = 4
    print('compiled')
f()
