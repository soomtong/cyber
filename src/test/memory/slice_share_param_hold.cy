-- Parameters and captures that an inner block assigns a borrow of a list element get a `_hold` local, so they can keep
-- it after the block.
fn find(best &str, xs [][]str) -> int:
    for xs |&row|:
        if row.len() > 1:
            best = &row[1]
    print(best)
    return 0

fn first(best &str, xs [][]str):
    if xs.len() > 0:
        best = &xs[0][0]
        print(best)

fn main():
    xs := [][]str{{'a%{1}'}, {'b%{1}', 'c%{1}'}}
    s := 'q%{1}'
    _ = find(&s, xs)
    first(&s, xs)
    o := ?&str(&s)
    if o |p|:
        if xs.len() > 0:
            p = &xs[0][0]
        print(p)

--cytest: pass
--c1
--a1
--a1
