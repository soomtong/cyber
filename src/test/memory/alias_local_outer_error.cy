-- The record of a borrow taken in a block ends with the block, so a local of an outer block can not keep the borrow.
a := ^Array[int]{1, 2, 3}
b := a
r := &a.*[0]
if r.* == 1:
    r = &a.*[1]
for 0..100 |i|:
    b.* << i
print(r.*)

--cytest: error
--CompileError: `r` would keep a borrow of a place behind a reference after this block ends, but the place is checked only while the block runs. Declare a new local in this block for the borrow, or keep a reference (`^T`) instead of a borrow.
--
--@MainPath():6:9:
--    r = &a.*[1]
--        ^~~~~~~
--
