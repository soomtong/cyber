-- A struct that holds a borrow of a place behind a reference keeps the place recorded.
type W:
    p &int

a := ^Array[int]{1, 2, 3}
b := a
w := W{p: &a.*[0]}
for 0..100 |i|:
    b.* << i
print(w.p.*)

--cytest: panic
--panic: Cannot change `b.*` while a local borrows `a.*[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():9:5 main:
--    b.* << i
--    ^
