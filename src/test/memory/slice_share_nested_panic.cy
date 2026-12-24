-- A copy of an inner slice shares its elements too: the borrow marks each slice on the way (N-61).
fn f():
    zs := [][][]str{{{'a'.repeat(30), 'b'}}}
    u := &zs[0][0][0]
    for zs |row|:
        row[0] = {'z'}
    print(u.*)

f()

--cytest: panic
--panic: Cannot change `row[0]` while a local borrows `zs[0][0][0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():6:9 f:
--        row[0] = {'z'}
--        ^
--@MainPath():9:1 main:
--f()
--^
