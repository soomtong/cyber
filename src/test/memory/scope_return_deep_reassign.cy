-- A local of a `scope` function that held a borrow behind another reference can be returned after it is given a
-- borrow behind the `scope` parameter (N-42).
type H:
    xs []str
    next ?^H

fn pick(scope hr &^H) -> scope &str:
    q := &hr.next.?.xs[0]
    q = &hr.xs[0]
    return q

fn pick_copy(scope hr &^H) -> scope &str:
    for hr.next.?.xs |&x|:
        y := x
        y = &hr.xs[0]
        return y
    return &hr.xs[0]

h := ^H{xs: {'b'}, next: ^H{xs: {'a'}, next: none}}
print(pick(&h).*)
print(pick_copy(&h).*)

--cytest: pass
