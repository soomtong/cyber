-- N-221. A call gets a list that holds slices, and an exclusive borrow of an element of a copy of the list.
type It:
    s str

fn mk(s str) -> It:
    return It{s: s.concat('!')}

-- Crash: `t` points into the element that `p` replaces.
fn show(o &[][]It, p &&[]It):
    t := &o.*[1][0].s
    p.* = {}
    p.* << mk('junk')
    print(t.*)

xs := [][]It{{mk('a')}, {mk('b')}}
ys := xs
show(&ys, &&xs[1])
