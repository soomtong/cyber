-- A branch of the iterable releases its temporary before the loop marks what it borrows (N-148).
type T:
    id int
type H:
    with NoCopy
    xs []int
    ss []str
global g ?^H = none
global armed bool = false
fn (&&T) @deinit():
    if armed:
        armed = false
        g.?.xs = {}
fn idx(t ^T) -> int: return t.id
fn mk() -> ^T: return ^T{id: 1}
fn new() -> ^H:
    h := ^H{xs: {}, ss: {}}
    for 0..64 |i|: h.xs.append(i)
    g = h
    return h
fn (scope &H) sp(t ^T) -> scope [&]int: return self.xs.span()
fn f(h ^H, c bool):
    for (if (c) h.sp(mk()) else h.sp(mk())) |x|:
        print(x)
f(new(), true)

--cytest: error
--CompileError: `h` borrows a place behind a reference, but a temporary `^T` of the branch is released before the loop starts, and its `@deinit` could change the place. Keep the temporary in a local first.
--
--@MainPath():23:17:
--    for (if (c) h.sp(mk()) else h.sp(mk())) |x|:
--                ^
--
