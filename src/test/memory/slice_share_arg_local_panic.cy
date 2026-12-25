-- A local that holds a part of a list shares the buffer of the list (N-218).
type It:
    s str

fn mk(s str) -> It:
    return It{s: s.concat('!')}

fn show(o &It, p &&[]It):
    p.* = {}
    p.* << mk('junk')
    print(o.s)

xs := [][]It{{mk('a')}, {mk('b')}}
ys := xs[1..2]
show(&ys[0][0], &&xs[1])

--cytest: panic
--panic: Cannot pass an exclusive borrow of `xs[1]` together with a borrow of `ys[0][0]`, which shares its memory, because the function could free what the borrow points to.
--
--[trace]
--@MainPath():15:17 main:
--show(&ys[0][0], &&xs[1])
--                ^
