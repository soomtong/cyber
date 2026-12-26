-- An option of a value that owns no memory (`?fn() -> int`) is checked too when its payload is borrowed (N-13).
type M:
    cb ?fn() -> int

fn one() -> int:
    return 1

m := ^M{cb: one}
h2 := m
c := &m.cb.?
h2.cb = none
print(c.*())

--cytest: panic
--panic: Cannot change `h2.cb` while a local borrows `m.cb.?`, which shares its memory, because the borrow would point to the payload of another case. Change it after the last use of that local.
--
--[trace]
--@MainPath():11:1 main:
--h2.cb = none
--^
