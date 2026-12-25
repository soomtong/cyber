-- The shared borrow is a list, and the exclusive one is an element of it (N-218).
type It:
    s str

fn mk(s str) -> It:
    return It{s: s.concat('!')}

fn show(o &It, p &&[]It):
    p.* = {}
    p.* << mk('junk')
    print(o.s)

fn showr(o &[]It, p &&It):
    t := &o.*[0].s
    p.* = mk('junk')
    print(t.*)

xs := [][]It{{mk('a')}, {mk('b')}}
ys := xs
showr(&ys[1], &&xs[1][0])

--cytest: panic
--panic: Cannot pass an exclusive borrow of `xs[1][0]` together with a borrow of `ys[1]`, which shares its memory, because the function could free what the borrow points to.
--
--[trace]
--@MainPath():20:15 main:
--showr(&ys[1], &&xs[1][0])
--              ^
