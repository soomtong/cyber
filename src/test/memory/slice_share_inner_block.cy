-- The marks of a borrow that an inner block gives an outer local end at its last use, and a new borrow replaces them.
type W:
    p &str

fn main():
    xs := [][]str{{'a%{1}'}, {'b%{1}'}, {'c%{1}'}}
    v := xs
    var best ?&str = none
    for xs |i, row|:
        if row[0].len() > 1 and i > 0:
            best = &xs[i][0]
    print(best.?.*)
    v[0] = {'z'}
    print(v[0][0])
    w := W{p: &v[2][0]}
    if v.len() > 2:
        w = W{p: &xs[1][0]}
    print(w.p.*)
    v[1] = {'y'}
    print(v[1][0])

--cytest: pass
--c1
--z
--b1
--y
