-- A borrow that an `if` expression gives is recorded like one that is written alone.
a := ^Array[int]{1, 2, 3}
b := a
c := true
r := if (c) &a.*[0] else &a.*[1]
for 0..100 |i|:
    b.* << i
print(r.*)

--cytest: panic
--panic: Cannot change `b.*` while a local borrows `a.*[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():7:5 main:
--    b.* << i
--    ^
