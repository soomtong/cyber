-- A loop over an inner slice marks the slices that hold it too: replacing it through a copy would free what the
-- loop goes over (N-61).
fn f():
    rows := [][][]str{{{'a'.repeat(30)}}, {{'b'}}}
    v := rows
    for rows[0] |&r|:
        v[0] = {{'z'}}
        print(r.*[0])

f()

--cytest: panic
--panic: Cannot change `v[0]` while a call or a loop up the stack borrows `rows[0]`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():7:9 f:
--        v[0] = {{'z'}}
--        ^
--@MainPath():10:1 main:
--f()
--^
