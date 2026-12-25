-- A computed index is held in a local, so that the check reads the same element (N-218).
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
i := 0
show(&ys[i + 1][0], &&xs[i + 1])

--cytest: panic
--panic: Cannot pass an exclusive borrow of `xs[i + 1]` together with a borrow of `ys[i + 1][0]`, which shares its memory, because the function could free what the borrow points to.
--
--[trace]
--@MainPath():16:21 main:
--show(&ys[i + 1][0], &&xs[i + 1])
--                    ^
