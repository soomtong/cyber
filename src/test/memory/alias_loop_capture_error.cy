-- A borrow of a loop capture can not outlive the loop when the list is behind a reference: `q.* = {}` would free what
-- `prev` points to (N-57).
p := ^[]str{'a%{1}', 'b%{2}'}
q := p
var prev ?&str = none
for p.* |&x|:
    prev = x
q.* = {}
print(prev.?.*)

--cytest: error
--CompileError: `prev` would keep a borrow of a loop capture after the loop ends, but the place behind a reference is checked only while the loop runs. Borrow the place before the loop and iterate that (`l := &p.*`, then `for l |&x|:`), or keep a copy of the value.
--
--@MainPath():7:12:
--    prev = x
--           ^
--
