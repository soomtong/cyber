-- The exclusive borrow is what a `scope` call returned (N-218).
type It:
    s str

fn mk(s str) -> It:
    return It{s: s.concat('!')}

fn show(o &It, p &&[]It):
    p.* = {}
    p.* << mk('junk')
    print(o.s)

fn at(scope xs &&[][]It, i int) -> scope &&[]It:
    return &&xs.*[i]

xs := [][]It{{mk('a')}, {mk('b')}}
ys := xs
show(&ys[1][0], at(&&xs, 1))

--cytest: panic
--panic: Cannot pass an exclusive borrow of `at(&&xs, 1)` together with a borrow of `ys[1][0]`, which shares its memory, because the function could free what the borrow points to.
--
--[trace]
--@MainPath():18:17 main:
--show(&ys[1][0], at(&&xs, 1))
--                ^
