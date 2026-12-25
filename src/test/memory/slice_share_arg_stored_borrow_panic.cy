-- A borrow of the index that was stored in a value which another local borrows.
type It:
    s str

fn put(b &It, a &&It) -> int:
    a.* = It{s: b.s.concat('w')}
    return 1

type Holder:
    k &int

type Pair:
    a &int
    b &Holder

fn eat(o &It, r int):
    _ = r

fn first(scope o &It, p Pair) -> scope &It:
    p.b.k.* = 0
    return o

fn main():
    xs := []It{It{s: 'a'.concat('!')}, It{s: 'b'.concat('!')}}
    ys := xs
    zs := []It{It{s: 'c'}}
    other := It{s: 'c'}
    d := 0
    k := 7
    h := Holder{k: &d}
    h.k = &k
    p := Pair{a: &d, b: &h}
    o := &ys[0]
    eat(first(&other, p), put(&other, &&xs[k]))
    print(o.s)

--cytest: panic
--panic: Cannot change `xs[k]` while a local borrows `ys[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():34:39 main:
--    eat(first(&other, p), put(&other, &&xs[k]))
--                                      ^
--@MainPath(): main
