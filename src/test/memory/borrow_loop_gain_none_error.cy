-- A local that holds no borrow when the loop begins (`none`) gains one in the loop (N-46).
s2 := []str{'b'.repeat(30)}
var t ?&str = none
var q ?&str = none
for 0..2 |i|:
    q = t
    t = &s2[0]
s2 = {'c'}
if q |x|:
    print(x.*)

--cytest: error
--CompileError: `q` gets a borrow of `t` in this loop that it did not hold when the loop began, and the loop names `t` elsewhere: the next iteration could change `t` before the checker sees the borrow. Declare `q` in the loop, or keep an index or a reference (`^T`) instead.
--
--@MainPath():6:9:
--    q = t
--        ^
--
