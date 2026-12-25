-- The capture of an inner loop over a field of the outer capture borrows from the same list (N-57).
type HS:
    xs []str

p := ^[]HS{HS{xs: {'a%{1}', 'b%{2}'}}}
q := p
var prev ?&str = none
for p.* |&h|:
    for h.xs |&x|:
        prev = x
q.* = {}
print(prev.?.*)

--cytest: error
--CompileError: `prev` would keep a borrow of a loop capture after the loop ends, but the place behind a reference is checked only while the loop runs. Borrow the place before the loop and iterate that (`l := &p.*`, then `for l |&x|:`), or keep a copy of the value.
--
--@MainPath():10:16:
--        prev = x
--               ^
--
