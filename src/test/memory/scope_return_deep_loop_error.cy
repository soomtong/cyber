-- A local declared before a loop can not first get a borrow behind another reference in the loop: a copy that an
-- earlier statement makes in the next iteration would hold it (N-42).
type H:
    xs []str
    next ?^H

fn pick(scope hr &^H) -> scope &str:
    var q &str = &hr.xs[0]
    var p &str = &hr.xs[0]
    for hr.next.?.xs |&x|:
        q = p
        p = x
    return q

h := ^H{xs: {'b'}, next: ^H{xs: {'a', 'c'}, next: none}}
print(pick(&h).*)

--cytest: error
--CompileError: `p` would carry a borrow of a place behind a reference other than the `scope` parameter into the next iteration of this loop, where a `scope` function cannot follow it. Declare `p` in the loop, or keep a reference (`^T`) instead.
--
--@MainPath():12:13:
--        p = x
--            ^
--
