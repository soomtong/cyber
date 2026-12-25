-- `^Q`의 @deinit이 반환할 빌림의 리스트를 비운다
-- 고침(2026-12-23, 0.5.14 뒤): 'Cannot change `g.?.xs` while a local borrows ...' panic
type H:
    with NoCopy
    xs []int
type Q:
    n int
global g ?^H = none
global armed bool = false
fn (&&Q) @deinit():
    if armed:
        armed = false
        g.?.xs = {}
fn new() -> ^H:
    h := ^H{xs: {}}
    for 0..64 |i|: h.xs.append(i)
    g = h
    return h
h := new()
fn qn(q ^Q) -> int: return q.n
fn pick(scope h ^H) -> scope &int: return &h.xs[qn(^Q{n: 1})]
armed = true
r := pick(h)
print(r.*)
