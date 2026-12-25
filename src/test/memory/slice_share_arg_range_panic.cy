-- A slice that a call takes an element of shares the buffer of the list that it is made from (N-218).
type It:
    s str

fn mk(s str) -> It:
    return It{s: s.concat('!')}

fn show(o &It, p &&[]It):
    p.* = {}
    p.* << mk('junk')
    print(o.s)

xs := [][]It{{mk('a')}, {mk('b')}}
show(&xs[1..2][0][0], &&xs[1])

--cytest: panic
--panic: Cannot pass an exclusive borrow of `xs[1]` together with a borrow of `xs[1..2][0][0]`, which shares its memory, because the function could free what the borrow points to.
--
--[trace]
--@MainPath():14:23 main:
--show(&xs[1..2][0][0], &&xs[1])
--                      ^
