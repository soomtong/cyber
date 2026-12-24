global g []int = {1, 2, 3}

fn f(xs &[]int):
    g = {}
    print(xs.len())

f(&g)

--cytest: panic
--panic: Cannot change `g` while a call or a loop up the stack borrows it, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():4:5 f:
--    g = {}
--    ^
--@MainPath():7:1 main:
--f(&g)
--^
