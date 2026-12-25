-- A borrow of the index that a moved local gives to an earlier argument.
type It:
    s str

fn put(b &It, a &&It) -> int:
    a.* = It{s: b.s.concat('w')}
    return 1

fn eat(o &It, r int):
    _ = r

fn first(scope o &It, k &&int) -> scope &It:
    k.* = 0
    return o

fn main():
    xs := []It{It{s: 'a'.concat('!')}, It{s: 'b'.concat('!')}}
    ys := xs
    other := It{s: 'c'}
    k := 7
    b := &&k
    o := &ys[0]
    eat(first(&other, move b), put(&other, &&xs[k]))
    print(o.s)

--cytest: panic
--panic: Cannot change `xs[k]` while a local borrows `ys[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():23:44 main:
--    eat(first(&other, move b), put(&other, &&xs[k]))
--                                           ^
--@MainPath(): main
