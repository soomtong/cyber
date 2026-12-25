-- A borrow of another field of the same owner is a new borrow: a write to `p.b` does not conflict with a borrow of
-- `p.a` (N-46).
type P:
    a []str
    b []str

p := P{a: {'a'.repeat(30)}, b: {'b'.repeat(30)}}
var t &str = &p.a[0]
for 0..2 |i|:
    print(t.*)
    p.b = {'c'.repeat(40)}
    t = &p.b[0]

--cytest: error
--CompileError: `t` gets a borrow of `p` in this loop that it did not hold when the loop began, and the loop uses `t` again. The next iteration would use that borrow before the checker sees it. Declare `t` in the loop, or keep an index or a reference (`^T`) instead.
--
--@MainPath():12:9:
--    t = &p.b[0]
--        ^~~~~~~
--
