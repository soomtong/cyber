-- A `break` leaves only the innermost loop: the loop around it still begins its next iteration with the borrow.
s1 := []str{'a'}
s2 := []str{'b'}
var t &str = &s1[0]
var q &str = &s1[0]
for 0..2 |j|:
    q = t
    for 0..2 |i|:
        t = &s2[0]
        break
s2 = {'c'}
print(q.*)

--cytest: error
--CompileError: `t` gets a borrow of `s2` in this loop that it did not hold when the loop began, and the loop uses `t` again: the next iteration would use that borrow before the checker sees it. Declare `t` in the loop, or keep an index or a reference (`^T`) instead.
--
--@MainPath():9:13:
--        t = &s2[0]
--            ^~~~~~
--
