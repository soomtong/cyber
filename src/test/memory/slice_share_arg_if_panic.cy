-- An `if` expression gives one of two borrows (N-218).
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
d := mk('d')
c := true
show(if (c) &ys[1][0] else &d, &&xs[1])

--cytest: panic
--panic: Cannot pass an exclusive borrow of `xs[1]` together with a borrow of `if (c) &ys[1][0] else &d`, which shares its memory, because the function could free what the borrow points to.
--
--[trace]
--@MainPath():17:32 main:
--show(if (c) &ys[1][0] else &d, &&xs[1])
--                               ^
