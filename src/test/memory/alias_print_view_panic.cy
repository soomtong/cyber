type Item:
    with Display
    n int

type Box:
    m Map[str, Item]

global g ^Box = ^Box{m: Map[str, Item]{}}

fn (&Item) text() -> str:
    for 0..200 |i|:
        g.m[str(i)] = Item{n: i}
    return 'item'

h := g
h.m['a'] = Item{n: 1}
print(h.m)

--cytest: panic
--panic: Cannot change `g.m` while a call or a loop up the stack borrows `h.m`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():17:1 main:
--print(h.m)
--^
