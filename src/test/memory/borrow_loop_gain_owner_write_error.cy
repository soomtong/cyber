-- A loop that names the new owner elsewhere, here to write an element, can not give it a borrow (N-46).
xs := []str{'a'.repeat(30), 'b'.repeat(30)}
ys := []str{'y'.repeat(30)}
var t &str = &ys[0]
for 0..xs.len() |i|:
    if xs[i].len() > 3:
        xs[1 - i] += '!'
    t = &xs[i]
print(t.*)

--cytest: error
--CompileError: `t` gets a borrow of `xs` in this loop that it did not hold when the loop began, and the loop names `xs` elsewhere. The next iteration could change `xs` before the checker sees the borrow. Declare `t` in the loop, or keep an index or a reference (`^T`) instead.
--
--@MainPath():8:9:
--    t = &xs[i]
--        ^~~~~~
--
