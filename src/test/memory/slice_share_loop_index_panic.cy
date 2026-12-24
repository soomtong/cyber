-- A loop over a slice at a computed index still marks the outer slice (N-61).
fn f(k int):
    rows := [][][]str{{{'a'.repeat(30)}}, {{'b'}}}
    v := rows
    for rows[k - 1] |&r|:
        v[0] = {{'z'}}
        print(r.*[0])

f(1)

--cytest: panic
--panic: Cannot change `v[0]` while a call or a loop up the stack borrows `rows[k - 1]`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():6:9 f:
--        v[0] = {{'z'}}
--        ^
--@MainPath():9:1 main:
--f(1)
--^
