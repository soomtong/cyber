global g Map[str, int] = Map[str, int]{a: 1}

fn f(m &Map[str, int]):
    for 0..200 |i|:
        g[str(i)] = i
    print(m.size())

f(&g)

--cytest: panic
--panic: Cannot change `g` while a call or a loop up the stack borrows it, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():5:9 f:
--        g[str(i)] = i
--        ^
--@MainPath():8:1 main:
--f(&g)
--^
