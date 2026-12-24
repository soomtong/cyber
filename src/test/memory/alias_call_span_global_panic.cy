-- A span that `.span()` returns borrows `G` while `take` runs: changing `G` there would free the elements.
global G []str = {'aaaaaaaaaaaaaaaaaaaaaaaa', 'b'}

fn take(xs [&]str) -> str:
    G = {}
    return xs[0]

print(take(G.span()))

--cytest: panic
--panic: Cannot change `G` while a call or a loop up the stack borrows `G.span()`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():5:5 take:
--    G = {}
--    ^
--@MainPath():8:7 main:
--print(take(G.span()))
--      ^
