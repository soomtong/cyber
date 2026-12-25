-- A loop over a list in the payload of an option marks the outer list too: a write through a copy of the outer list
-- frees the elements that the loop is at.
type P:
    ys []str
type H:
    o ?P

xs := []H{H{o: P{ys: {'q%{1}'}}}}
v := xs[0..1]
for xs[0].o.?.ys |&x|:
    v[0] = H{o: P{ys: {}}}
    print(x.*)

--cytest: panic
--panic: Cannot change `v[0]` while a call or a loop up the stack borrows `xs[0].o.?.ys`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():11:5 main:
--    v[0] = H{o: P{ys: {}}}
--    ^
