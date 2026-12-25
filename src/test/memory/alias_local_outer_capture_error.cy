-- The capture of an option that a `scope` call returns is checked until the body ends: a local of an outer block can
-- not keep it, also inside a struct (N-16).
type H:
    xs []str

type W:
    p ?&str

fn opt_of(scope hr &^H) -> scope ?&str:
    return &hr.xs[0]

h := ^H{xs: {'a'.repeat(30)}}
h2 := h
w := W{p: none}
if (opt_of(&h)) |r|:
    w = W{p: r}
h2.xs = {'zz'}
print(w.p.?.len())

--cytest: error
--CompileError: `w` would keep a borrow of a place behind a reference after this block ends, but the place is checked only while the block runs. Declare a new local in this block for the borrow, or keep a reference (`^T`) instead of a borrow.
--
--@MainPath():16:10:
--    w = W{p: r}
--         ^~~~~~
--
