-- A branch that borrows an element of an inner list at an index that ends with the branch (a `switch` capture) cannot
-- be kept in a local (N-319).
type It:
    ns []int
type Ch enum:
    case a int
    case b int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn main():
    xs := [][]It{{mk(1)}, {mk(50)}}
    ys := xs
    ch := Ch.a(0)
    v := switch ch:
        case .a |i| => &ys[i][0].ns[0]
        case .b |i| => &ys[0][0].ns[0]
    print(v.*)

--cytest: error
--CompileError: `&ys[i][0].ns[0]` borrows into the elements of a list in a branch that cannot be found again after the statement (a computed index or a call), so the borrow cannot be checked while a local keeps it. Compute the index or the list in a statement before this one.
--
--@MainPath():15:24:
--        case .a |i| => &ys[i][0].ns[0]
--                       ^~~~~~~~~~~~~~~
--
