-- The exclusive borrow is in a literal that the function gets (N-218).
type It:
    s str

fn mk(s str) -> It:
    return It{s: s.concat('!')}

fn show(o &It, p &&[]It):
    p.* = {}
    p.* << mk('junk')
    print(o.s)

type L:
    p &&[]It

fn showl(o &It, l L):
    l.p.* = {}
    l.p.* << mk('junk')
    print(o.s)

xs := [][]It{{mk('a')}, {mk('b')}}
ys := xs
showl(&ys[1][0], L{p: &&xs[1]})

--cytest: panic
--panic: Cannot pass an exclusive borrow of `xs[1]` together with a borrow of `ys[1][0]`, which shares its memory, because the function could free what the borrow points to.
--
--[trace]
--@MainPath():23:23 main:
--showl(&ys[1][0], L{p: &&xs[1]})
--                      ^
