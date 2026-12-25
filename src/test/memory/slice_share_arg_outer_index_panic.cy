-- An argument of an outer call changes the index of the outer list in the exclusive borrow of an inner call. The check
-- runs before that argument, so it covers the outer list and not `vs[1].t` (N-224).
type It:
    s str

type V:
    t []It

fn first(scope o &It, k &&int) -> scope &It:
    k.* = 0
    return o

fn put(b &It, a &&It) -> int:
    a.* = It{s: 'ne'.concat('w')}
    return 1

fn eat(o &It, r int):
    _ = r

fn main():
    vs := []V{V{t: []It{It{s: 'a'.concat('!')}}}, V{t: []It{It{s: 'b'.concat('!')}}}}
    ws := vs
    other := It{s: 'c'}
    k := 1
    o := &ws[0].t[0]
    eat(first(&other, &&k), put(&other, &&vs[k].t[0]))
    print(o.s)

--cytest: panic
--panic: Cannot change `vs[k].t[0]` while a local borrows `ws[0].t[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():26:41 main:
--    eat(first(&other, &&k), put(&other, &&vs[k].t[0]))
--                                        ^
--@MainPath(): main
