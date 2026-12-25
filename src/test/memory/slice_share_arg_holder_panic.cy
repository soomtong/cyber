-- The function got a value that holds the exclusive borrow (N-218).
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

fn go(o &It, l &&L):
    l.p.* = {}
    l.p.* << mk('junk')
    print(o.s)

fn via(l &&L, ys [][]It):
    go(&ys[1][0], l)

xs := [][]It{{mk('a')}, {mk('b')}}
l := L{p: &&xs[1]}
via(&&l, xs)

--cytest: panic
--panic: Cannot pass an exclusive borrow of `l` together with a borrow of `ys[1][0]`, which shares its memory, because the function could free what the borrow points to.
--
--[trace]
--@MainPath():22:19 via:
--    go(&ys[1][0], l)
--                  ^
--@MainPath():26:1 main:
--via(&&l, xs)
--^
