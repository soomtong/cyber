-- A local that borrows `n.next.?` keeps the field checked: changing it through another name would leave the borrow
-- pointing at `none` (N-13).
type N:
    v int
    next ?^N

n := ^N{v: 1, next: ^N{v: 2, next: none}}
h2 := n
nx := &n.next.?
h2.next = none
print(nx.v)

--cytest: panic
--panic: Cannot change `h2.next` while a local borrows `n.next.?`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():10:1 main:
--h2.next = none
--^
