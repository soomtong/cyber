global L ^[]str = ^[]str{'a', 'b'}

l := L
for l |x|:
    L.*.append(x)

--cytest: panic
--panic: Cannot change `L.*` while a call or a loop up the stack borrows `l`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():5:5 main:
--    L.*.append(x)
--    ^
