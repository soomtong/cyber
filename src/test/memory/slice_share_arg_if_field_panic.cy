-- An `if` expression is a part of the literal that the function gets (N-218).
type It:
    s str

fn mk(s str) -> It:
    return It{s: s.concat('!')}

fn show(o &It, p &&[]It):
    p.* = {}
    p.* << mk('junk')
    print(o.s)

type Both:
    o &It
    p &&[]It

fn showb(b Both):
    b.p.* = {}
    b.p.* << mk('junk')
    print(b.o.s)

xs := [][]It{{mk('a')}, {mk('b')}}
ys := xs
d := mk('d')
c := true
showb(Both{o: if (c) &ys[1][0] else &d, p: &&xs[1]})

--cytest: panic
--panic: Cannot pass an exclusive borrow of `xs[1]` together with a borrow of `if (c) &ys[1][0] else &d`, which shares its memory, because the function could free what the borrow points to.
--
--[trace]
--@MainPath():26:44 main:
--showb(Both{o: if (c) &ys[1][0] else &d, p: &&xs[1]})
--                                           ^
