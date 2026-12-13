-- A `scope` function can not return a local that the left side of `?else` gave a borrow behind another
-- reference (N-42).
type H:
    xs []str
    next ?^H

fn (scope &H) opt() -> scope ?&str:
    return &self.xs[0]

fn pick(scope hr &^H) -> scope &str:
    o := hr.next.?.opt()
    y := o ?else &hr.xs[0]
    return y

h := ^H{xs={'b'}, next=^H{xs={'a'}, next=none}}
print(pick(&h).*)

--cytest: error
--CompileError: Can not return a borrow of a place behind `y`. A `scope` function returns borrows of places in `hr` or behind the reference that `hr` is or points to: the caller checks only those. Return the reference (`^T`) instead.
--
--@MainPath():13:5:
--    return y
--    ^~~~~~~~
--
