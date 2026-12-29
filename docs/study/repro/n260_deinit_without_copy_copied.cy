-- N-260: a value whose type has `@deinit` and no `@copy` is copied byte for byte, and both copies are destructed.
-- Expected 0 for each line: the copy, a copied field of a local, and a field taken out of a temporary all print -1.
global live int = 0
type R:
    n int
fn (&R) @deinit():
    live -= 1
fn mkR(n int) -> R:
    live += 1
    return R{n: n}
type N:
    n int
    r R
fn f1():
    x := N{n: 1, r: mkR(1)}
    z := x.r
fn f2():
    x := mkR(2)
    z := x
fn f3():
    z := N{n: 1, r: mkR(3)}.r
f1()
print('copy field of local: %{live}')
live = 0
f2()
print('copy local: %{live}')
live = 0
f3()
print('field of temp: %{live}')
