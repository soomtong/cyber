-- A computed value in a literal that holds a borrow is read in its order. The arguments after it are still checked.
type It:
    s str

fn show(o &It, a &&It) -> int:
    a.* = It{s: 'ne'.concat('w')}
    print(o.s)
    return 1

fn (&It) with(r int) -> int:
    return r

type P:
    o &It
    n int

fn pair(p P, r int) -> int:
    return p.n + r

fn zero() -> int:
    return 0

fn main():
    xs := []It{It{s: 'a'.concat('!')}, It{s: 'b'.concat('!')}}
    ys := xs
    zs := []It{It{s: 'c'}}
    k := 0
    _ = pair(P{o: &zs[0], n: k % 2}, zero() + show(&ys[0], &&xs[0]))

--cytest: panic
--panic: Cannot pass an exclusive borrow of `xs[0]` together with a borrow of `ys[0]`, which shares its memory, because the function could free what the borrow points to.
--
--[trace]
--@MainPath():28:60 main:
--    _ = pair(P{o: &zs[0], n: k % 2}, zero() + show(&ys[0], &&xs[0]))
--                                                           ^
--@MainPath(): main
