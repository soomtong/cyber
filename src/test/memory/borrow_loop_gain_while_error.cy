-- The condition of a `while` loop runs in every iteration, so it names the local again (N-46).
s1 := []str{'a'.repeat(30)}
s2 := []str{'bb'.repeat(30)}
var t &str = &s1[0]
while t.len() < 40:
    s2 = {'c'.repeat(50)}
    t = &s2[0]
print(t.*)

--cytest: error
--CompileError: `t` gets a borrow of `s2` in this loop that it did not hold when the loop began, and the loop uses `t` again. The next iteration would use that borrow before the checker sees it. Declare `t` in the loop, or keep an index or a reference (`^T`) instead.
--
--@MainPath():7:9:
--    t = &s2[0]
--        ^~~~~~
--
