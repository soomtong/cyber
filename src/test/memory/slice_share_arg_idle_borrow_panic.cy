-- A borrow of the index that no later argument uses does not turn the check of the arguments off (N-218).
type It:
    s str

fn show(o &It, a &&It) -> int:
    a.* = It{s: 'ne'.concat('w')}
    print(o.s)
    return 1

fn (&It) with(r int) -> int:
    return r

fn main():
    xs := []It{It{s: 'a'.concat('!')}, It{s: 'b'.concat('!')}}
    ys := xs
    zs := []It{It{s: 'c'}}
    k := 0
    b := &k
    _ = zs[k].with(show(&ys[0], &&xs[0]))
    print(b.*)

--cytest: panic
--panic: Cannot pass an exclusive borrow of `xs[0]` together with a borrow of `ys[0]`, which shares its memory, because the function could free what the borrow points to.
--
--[trace]
--@MainPath():19:33 main:
--    _ = zs[k].with(show(&ys[0], &&xs[0]))
--                                ^
--@MainPath(): main
