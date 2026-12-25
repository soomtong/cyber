-- A `scope` call that is lent an element at a computed index reads the index once.
type N:
    xs []str
global es []^N = {^N{xs: {'a%{1}'}}, ^N{xs: {'b%{2}'}}}
fn first(scope n &^N) -> scope &str:
    return &n.xs[0]
fn next(i int) -> int:
    print('next %{i}')
    return i + 1
i := 0
print(first(&es[next(i)]).*)
print(first(&es[i + 1]).*)
for 0..2 |k|:
    print(first(&es[1 - k]).*)

--cytest: pass
--next 0
--b2
--b2
--b2
--a1
