-- A `scope` function can not return a borrow of its own local through the loop back edge: `q = t` copies in the next
-- iteration the borrow of `s` that `t` got in this one (N-46).
type H:
    xs []str

fn pick(scope hr &H) -> scope &str:
    s := 'x'.repeat(30)
    var q &str = &hr.xs[0]
    var t &str = &hr.xs[0]
    for 0..2 |i|:
        q = t
        t = &s
    return q

h := H{xs: {'a'.repeat(30)}}
print(pick(&h).*)

--cytest: error
--CompileError: `t` gets a borrow of `s` in this loop that it did not hold when the loop began, and the loop uses `t` again. The next iteration would use that borrow before the checker sees it. Declare `t` in the loop, or keep an index or a reference (`^T`) instead.
--
--@MainPath():12:13:
--        t = &s
--            ^~
--
