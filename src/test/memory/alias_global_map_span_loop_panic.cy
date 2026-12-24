-- A loop over a span of a value in a global map marks the global (N-49).
global M Map[str, []str] = {}

fn each():
    M['a'] = {'x'.repeat(30)}
    for M['a'].span() |it|:
        print(it.len())
    for M['a'].span() |it|:
        M = {}
        print(it)

each()

--cytest: panic
--panic: Cannot change `M` while a call or a loop up the stack borrows `M['a'].span()`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():9:9 each:
--        M = {}
--        ^
--@MainPath():12:1 main:
--each()
--^
