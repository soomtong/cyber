-- A `scope` function can not return the capture of `while` on an option that holds a borrow behind another
-- reference (N-42).
type H:
    xs []str
    next ?^H

fn pick(scope hr &^H) -> scope &str:
    for hr.next.?.xs |&x|:
        o := ?&str(x)
        while o |y|:
            return y
    return &hr.xs[0]

h := ^H{xs={'b'}, next=^H{xs={'a'}, next=none}}
print(pick(&h).*)

--cytest: error
--CompileError: Can not return a borrow of a place behind `y`. A `scope` function returns borrows of places in `hr` or behind the reference that `hr` is or points to: the caller checks only those. Return the reference (`^T`) instead.
--
--@MainPath():11:13:
--            return y
--            ^~~~~~~~
--
