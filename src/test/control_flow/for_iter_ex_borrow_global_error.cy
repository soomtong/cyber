type D:
    n int

global G []D = {{n: 1}}
for G |&&d|:
    d.n = 2

--cytest: error
--CompileError: `|&&x|` cannot change the elements of `G` in place: a global holds it, and a call in the loop could move them. Write each element by its index: `for 0..G.len() |i|: G[i].n = 1`.
--
--@MainPath():5:5:
--for G |&&d|:
--    ^
--
