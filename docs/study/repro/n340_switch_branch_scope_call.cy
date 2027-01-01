-- Hole (old and new): a `switch` over a branch expression of `scope` calls does not mark what the calls lend, so the
-- capture outlives the element (N-332 follow-up records only the keep for inner lists). Without the branch
-- (`switch c0(&c).*`) it panics 'Cannot change `t[0]` while a local borrows `c`'.
-- Prints 1, 6148914691236517205, 7777.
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
    k := 0
    switch (if (k == 0) c0(&c) else c1(&c)).*:
        case .a |&it|:
            v := &it.ns[0]
            print(v.*)
            t := c.cs
            t[0] = Ch.a(mk(100))
            junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
            print(v.*)
            print(junk[0])
        else: pass
