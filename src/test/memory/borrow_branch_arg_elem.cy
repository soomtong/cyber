-- A branch expression passed as an argument marks only the element that holds its place, as a plain argument does, and
-- after the exclusive arguments: an exclusive borrow of another element of the same list passes (N-234, review).
fn sum(o &int, p &&int) -> int:
    p.* += o.*
    return p.*
fn main():
    ns := [][]int{{1, 2}, {3}}
    ms := ns
    d := 5
    k := 0
    print(sum(&ms[0][0], &&ns[0][1]))
    print(sum(if (k == 0) &ms[0][0] else &d, &&ns[0][1]))
    print(sum(if (k == 0) &ms[0][0] else &d, &&ns[1][0]))

--cytest: pass
