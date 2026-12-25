-- A local of an outer block that is an option of a borrow (`?&T`) can not keep a borrow whose mark lives in an inner
-- block either (N-16).
type H:
    xs []str

fn first_of(scope hr &^H) -> scope &str:
    return &hr.xs[0]

h := ^H{xs: {'a'.repeat(30)}}
h2 := h
var out ?&str = none
if true:
    r := first_of(&h)
    out = r
h2.xs = {'zz'}
print(out.?.len())

--cytest: error
--CompileError: `out` would keep a borrow of a place behind a reference after this block ends, but the place is checked only while the block runs. Declare a new local in this block for the borrow, or keep a reference (`^T`) instead of a borrow.
--
--@MainPath():14:11:
--    out = r
--          ^
--
