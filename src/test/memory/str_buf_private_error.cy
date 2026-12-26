-- The buffer of a `str` or a `Slice` is private: a borrow into it would outlive a reorder that puts an element without a
-- buffer in the slot (N-228).
fn main():
    xs := []str{'a'.repeat(30), 'b'}
    b := &xs[0].buf.?
    print(b.*.inner.length)

--cytest: error
--CompileError: Cannot access the private field `buf` in `str`. A symbol declared with `-` is only visible to the module that declares it.
--
--@MainPath():5:17:
--    b := &xs[0].buf.?
--                ^~~
--
