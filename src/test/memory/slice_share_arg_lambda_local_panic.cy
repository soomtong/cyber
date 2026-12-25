-- A borrow of a local of a lambda is not a borrow of the local around it that has the same number.
type It:
    s str

fn show(o &It, a &&It) -> int:
    a.* = It{s: 'ne'.concat('w')}
    print(o.s)
    return 1

fn (&It) with(r int) -> int:
    return r

fn read(k &int) -> int:
    return k.*

fn apply(f fn(int) -> int) -> int:
    return f(1)

fn main():
    k := 0
    xs := []It{It{s: 'a'.concat('!')}, It{s: 'b'.concat('!')}}
    ys := xs
    zs := []It{It{s: 'c'}}
    _ = zs[k].with(apply(|x| read(&x)) + show(&ys[0], &&xs[0]))

--cytest: panic
--panic: Cannot pass an exclusive borrow of `xs[0]` together with a borrow of `ys[0]`, which shares its memory, because the function could free what the borrow points to.
--
--[trace]
--@MainPath():24:55 main:
--    _ = zs[k].with(apply(|x| read(&x)) + show(&ys[0], &&xs[0]))
--                                                      ^
--@MainPath(): main
