-- A local declared before a loop can not get a borrow of another owner in the loop when the loop names that owner
-- elsewhere: an earlier statement of the next iteration could change the owner while the local borrows it (N-46).
s1 := []str{'a'.repeat(30)}
s2 := []str{'b'.repeat(30)}
var t &str = &s1[0]
for 0..2 |i|:
    if i == 1:
        s2 = {'c'.repeat(31)}
    if i == 0:
        t = &s2[0]
print(t.*)

--cytest: error
--CompileError: `t` gets a borrow of `s2` in this loop that it did not hold when the loop began, and the loop names `s2` elsewhere. The next iteration could change `s2` before the checker sees the borrow. Declare `t` in the loop, or keep an index or a reference (`^T`) instead.
--
--@MainPath():10:13:
--        t = &s2[0]
--            ^~~~~~
--
