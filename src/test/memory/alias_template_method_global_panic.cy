-- `G[0].sort()` calls the `<` of `K`, code of the program, which could change `G` and free the list being sorted.
type K:
    name str

global n int = 0

fn (&K) `<`(o &K) -> bool:
    n += 1
    if n == 3:
        G = {}
    return self.name < o.name

global G [][]K = {}

xs := []K{}
for 0..8 |i|: xs << K{name: 'name %{i}'}
G << xs
xs = {}
G[0].sort()

--cytest: panic
--panic: Cannot change `G` while a call or a loop up the stack borrows `G[0]`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
