-- 고침(2026-12-23, 0.5.14 뒤): `r` 줄에서 'Cannot change `g.?.xs` while a local borrows ...' panic
-- no map: a list, the temporary of the index expression has a @deinit
type T:
    id int
type H:
    with NoCopy
    xs []int
global g ?^H = none
global armed bool = false
fn (&&T) @deinit():
    if armed:
        armed = false
        print('T.deinit replaces list')
        g.?.xs = {}
fn idx(t ^T) -> int:
    return t.id
h := ^H{xs: {}}
g = h
for 0..64 |i|: h.xs.append(i)
armed = true
r := &h.xs[idx(^T{id: 1})]
print(r.*)
