-- The function got the exclusive borrow itself (N-218).
type It:
    s str

fn mk(s str) -> It:
    return It{s: s.concat('!')}

fn show(o &It, p &&[]It):
    p.* = {}
    p.* << mk('junk')
    print(o.s)

fn via(p &&[]It, ys [][]It):
    show(&ys[1][0], p)

xs := [][]It{{mk('a')}, {mk('b')}}
via(&&xs[1], xs)

--cytest: panic
--panic: Cannot pass an exclusive borrow of `p` together with a borrow of `ys[1][0]`, which shares its memory, because the function could free what the borrow points to.
--
--[trace]
--@MainPath():14:21 via:
--    show(&ys[1][0], p)
--                    ^
--@MainPath():17:1 main:
--via(&&xs[1], xs)
--^
