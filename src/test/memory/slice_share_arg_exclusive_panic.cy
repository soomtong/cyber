-- Both borrows are exclusive, and the first one can free the target of the other (N-218).
type It:
    s str

fn mk(s str) -> It:
    return It{s: s.concat('!')}

fn show(o &It, p &&[]It):
    p.* = {}
    p.* << mk('junk')
    print(o.s)

fn showx(p &&[]It, o &&It):
    p.* = {}
    p.* << mk('junk')
    print(o.s)

xs := [][]It{{mk('a')}, {mk('b')}}
ys := xs
showx(&&xs[1], &&ys[1][0])

--cytest: panic
--panic: Cannot pass an exclusive borrow of `ys[1][0]` together with a borrow of `xs[1]`, which shares its memory, because the function could free what the borrow points to.
--
--[trace]
--@MainPath():20:16 main:
--showx(&&xs[1], &&ys[1][0])
--               ^
