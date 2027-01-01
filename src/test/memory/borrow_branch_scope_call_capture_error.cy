-- A `scope` call in a branch that lends a list at the capture of a `switch` case (`&pk(&ys[i])`) borrows into a list
-- that cannot be marked after the statement, so a local cannot keep the value (N-323).
type It:
    ns []int
type Ch enum:
    case a int
    case b int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn pk(scope a &[]It) -> scope &It:
    return &a[0]
fn main():
    ys := [][]It{{mk(1)}, {mk(50)}}
    zs := []It{mk(7)}
    ch := Ch.a(0)
    v := switch ch:
        case .a |i| => &pk(&ys[i]).ns[0]
        case .b |i| => &zs[i].ns[0]
    print(v.*)

--cytest: error
--CompileError: `&pk(&ys[i]).ns[0]` borrows into the elements of a list in a branch that cannot be found again after the statement (a computed index or a call), so the borrow cannot be checked while a local keeps it. Compute the index or the list in a statement before this one.
--
--@MainPath():17:24:
--        case .a |i| => &pk(&ys[i]).ns[0]
--                       ^~~~~~~~~~~~~~~~~
--
