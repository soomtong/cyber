-- Both borrows are in one literal that the function gets (N-218).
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
showb(Both{o: &ys[1][0], p: &&xs[1]})

--cytest: panic
--panic: Cannot pass an exclusive borrow of `xs[1]` together with a borrow of `ys[1][0]`, which shares its memory, because the function could free what the borrow points to.
--
--[trace]
--@MainPath():24:29 main:
--showb(Both{o: &ys[1][0], p: &&xs[1]})
--                            ^
