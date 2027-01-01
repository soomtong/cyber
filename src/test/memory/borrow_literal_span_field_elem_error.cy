-- A borrow kept in a local into the elements that a span field of a literal of the statement lends (`&W{s:
-- cs.span()}.s[0][0]`) cannot be checked after the statement, an error (N-233).
type W:
    s [&][]int
fn main():
    cs := [][]int{{1, 2, 3, 4, 5, 6, 7, 8}, {2}}
    t := &W{s: cs.span()}.s[0][0]
    cs2 := cs
    cs2[0] = {}
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(t.*)

--cytest: error
--CompileError: `W{s: cs.span()}.s[0][0]` borrows into the elements of a list that cannot be found again after the statement, so the borrow cannot be checked while a local keeps it. Keep the list in a local first.
--
--@MainPath():7:10:
--    t := &W{s: cs.span()}.s[0][0]
--         ^~~~~~~~~~~~~~~~~~~~~~~~
--
