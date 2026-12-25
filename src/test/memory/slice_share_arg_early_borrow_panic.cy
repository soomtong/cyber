-- An argument of an outer call changes the index of an exclusive borrow through a borrow that an earlier statement made.
-- The check runs before that argument, so it covers the whole list (N-218).
type It:
    s str

fn first(scope o &It, k &&int) -> scope &It:
    k.* = 0
    return o

fn put(b &It, a &&It) -> int:
    a.* = It{s: b.s.concat('w')}
    return 1

fn eat(o &It, r int):
    _ = r

fn main():
    xs := []It{It{s: 'a'.concat('!')}, It{s: 'b'.concat('!')}}
    ys := xs
    other := It{s: 'c'}
    k := 7
    b := &&k
    o := &ys[0]
    eat(first(&other, b), put(&other, &&xs[k]))
    print(o.s)

--cytest: panic
--panic: Cannot change `xs[k]` while a local borrows `ys[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():24:39 main:
--    eat(first(&other, b), put(&other, &&xs[k]))
--                                      ^
--@MainPath(): main
