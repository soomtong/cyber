-- `&n.next.?` checks the option like `n.next.?` (N-13).
type N:
    v int
    next ?^N

n := ^N{v: 1, next: none}
nx := &n.next.?
print(nx.v)

--cytest: panic
--panic: Expected a value with the choice tag `1`, found `0`.
--
--[trace]
--@MainPath():7:7 main:
--nx := &n.next.?
--      ^
