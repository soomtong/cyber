-- A later field of a literal that calls a builtin function that changes the list (`o: xs.pop()`) after a branch
-- that borrows into its elements is an error (N-362 review).
type VO:
    r &int
    o ?[]int
fn gvo(v VO):
    print(v.r.*)
fn main():
    xs := [][]int{{1, 2, 3, 4, 5, 6, 7, 8}, {2, 3, 4, 5, 6, 7, 8, 9}}
    d := 5
    k := 1
    gvo(VO{r: if (k == 1) &xs[1][0] else &d, o: xs.pop()})

--cytest: error
--CompileError: `VO{r: if (k == 1) &xs[1][0] else &d, o: xs.pop()}` borrows into the elements of a list from a branch expression, but later code of the same argument, such as a later field of a literal, could change the place before the call gets the borrow. Compute that code in a statement before this one.
--
--@MainPath():12:9:
--    gvo(VO{r: if (k == 1) &xs[1][0] else &d, o: xs.pop()})
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
