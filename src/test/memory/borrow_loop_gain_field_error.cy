-- A borrow stored in a field of a container declared before the loop counts like one in a local (N-46).
type H:
    b &str

s1 := []str{'a'.repeat(30)}
s2 := []str{'b'.repeat(30)}
h := H{b: &s1[0]}
var q &str = &s1[0]
for 0..2 |i|:
    q = h.b
    h.b = &s2[0]
s2 = {'c'}
print(q.*)

--cytest: error
--CompileError: `h` gets a borrow of `s2` in this loop that it did not hold when the loop began, and the loop uses `h` again. The next iteration would use that borrow before the checker sees it. Declare `h` in the loop, or keep an index or a reference (`^T`) instead.
--
--@MainPath():11:11:
--    h.b = &s2[0]
--          ^~~~~~
--
