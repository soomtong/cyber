-- A local declared before a loop can not get a borrow of another owner in the loop when the loop names it again:
-- `q = t` would copy the borrow of `s2` in the next iteration, and `s2 = ...` after the loop would free what `q`
-- points to (N-46).
s1 := []str{'a'.repeat(30)}
s2 := []str{'b'.repeat(30)}
var t &str = &s1[0]
var q &str = &s1[0]
for 0..2 |i|:
    q = t
    t = &s2[0]
s2 = {'c'}
print(q.*)

--cytest: error
--CompileError: `t` gets a borrow of `s2` in this loop that it did not hold when the loop began, and the loop uses `t` again. The next iteration would use that borrow before the checker sees it. Declare `t` in the loop, or keep an index or a reference (`^T`) instead.
--
--@MainPath():10:9:
--    t = &s2[0]
--        ^~~~~~
--
