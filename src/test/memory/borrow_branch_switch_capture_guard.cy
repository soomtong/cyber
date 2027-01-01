-- A `switch` over a branch expression marks only what the branch that ran lends: the list of the other branch can change
-- in a case that borrows from the control (N-340).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
type Ch enum:
    case a It
    case b int
type C:
    cs []Ch
fn c0(scope c &C) -> scope &Ch:
    return &c.cs[0]
fn c1(scope c &C) -> scope &Ch:
    return &c.cs[1]
fn main():
    c := C{cs: {Ch.a(mk(1)), Ch.a(mk(2))}}
    e := C{cs: {Ch.a(mk(5)), Ch.a(mk(6))}}
    k := 1
    switch (if (k == 0) c0(&c) else c0(&e)).*:
        case .a |&it|:
            v := &it.ns[0]
            print(v.*)
            t := c.cs
            t[0] = Ch.a(mk(100))
            junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
            print(v.*)
        else: pass

--cytest: pass
