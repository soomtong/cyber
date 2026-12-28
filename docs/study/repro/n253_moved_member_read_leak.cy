-- N-253: reading a field of a moved member (`(move w.a).n`) never destructs the moved member.
use test
global live int = 0
type R:
    n int
fn (&R) @deinit():
    live -= 1
fn mkR(n int) -> R:
    live += 1
    return R{n: n}
type W:
    a R
    b R
fn f():
    w := W{a: mkR(5), b: mkR(6)}
    x := (move w.a).n
f()
print(live)
