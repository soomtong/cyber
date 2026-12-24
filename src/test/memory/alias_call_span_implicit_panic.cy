-- A list passed to a `[&]T` parameter is lent as a span, which borrows `G` while `take` runs.
global G []int = {1, 2, 3, 4}

fn take(xs [&]int) -> int:
    G = {}
    return xs[0]

fn read(xs [&]int) -> int:
    return xs[3]

print(read(G))
print(read(G.span()[..]))
print(take(G))

--cytest: panic
--panic: Cannot change `G` while a call or a loop up the stack borrows it, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():5:5 take:
--    G = {}
--    ^
--@MainPath():13:7 main:
--print(take(G))
--      ^
