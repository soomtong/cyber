-- A borrow that a multiple declaration keeps is recorded like one of a single declaration.
a := ^Array[int]{1, 2, 3}
b := a
r, k := &a.*[0], 1
for 0..100 |i|:
    b.* << i
print(r.* + k)

--cytest: panic
--panic: Cannot change `b.*` while a local borrows `a.*[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():6:5 main:
--    b.* << i
--    ^
