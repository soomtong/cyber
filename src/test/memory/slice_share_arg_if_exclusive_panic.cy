-- The exclusive borrow comes from an `if` expression while a local borrows the element (N-218).
type It:
    s str

fn mk(s str) -> It:
    return It{s: s.concat('!')}

fn show(o &It, p &&[]It):
    p.* = {}
    p.* << mk('junk')
    print(o.s)

xs := [][]It{{mk('a')}, {mk('b')}}
ys := xs
e := []It{}
c := true
r := &ys[1][0]
show(r, if (c) &&xs[1] else &&e)

--cytest: panic
--panic: Cannot change `if (c) &&xs[1] else &&e` while a local borrows `ys[1][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():18:9 main:
--show(r, if (c) &&xs[1] else &&e)
--        ^
