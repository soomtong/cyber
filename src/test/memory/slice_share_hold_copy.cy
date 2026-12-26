-- The copies of the marks of a `_hold` local end with the copy's last use.
fn main():
    xs := [][]str{{'a%{1}'}, {'b%{1}'}}
    v := xs
    var best ?&str = none
    if xs.len() > 1:
        best = &xs[0][0]
    other := best
    print(other.?.*)
    best = none
    v[0] = {'c'}
    print(v[0][0])

--cytest: pass
--a1
--c
