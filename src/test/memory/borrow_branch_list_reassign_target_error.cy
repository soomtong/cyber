-- A borrow local that the statement sets out of a branch expression of lists that reads it
-- (`p = &(if (k == 0) p else &a)[0].kids`) is an error: the list of the branch is read again after it (N-356 review).
type Tree:
    n int
    kids []Tree
global gk []Tree = {}
fn leaf(n int) -> Tree:
    return Tree{n: n, kids: {}}
fn main():
    a := []Tree{Tree{n: 1, kids: {leaf(2), leaf(3)}}}
    b := []Tree{Tree{n: 4, kids: {leaf(5), leaf(6)}}}
    gk = b
    k := 0
    var p &[]Tree = &b
    p = &(if (k == 0) p else &a)[0].kids
    gk[0] = leaf(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(p[0].n)

--cytest: error
--CompileError: `p` borrows into the elements of a list in a branch that cannot be found again after the statement (a computed index or a call), so the borrow cannot be checked while a local keeps it. Compute the index or the list in a statement before this one.
--
--@MainPath():15:23:
--    p = &(if (k == 0) p else &a)[0].kids
--                      ^
--
