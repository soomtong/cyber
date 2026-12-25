-- A write into a slice at an index that is not a constant or a local checks the slice that holds it (N-61).
type R:
    tags []str

fn f(k int):
    rows := [][]R{{R{tags: {'a'.repeat(30)}}}, {R{tags: {'b'}}}}
    t := &rows[0][0].tags[0]
    v := rows
    v[k - 1][0].tags = {'z'}
    print(t.*)

f(1)

--cytest: panic
--panic: Cannot change `v[k - 1][0].tags` while a local borrows `rows[0][0].tags[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():9:5 f:
--    v[k - 1][0].tags = {'z'}
--    ^
--@MainPath():12:1 main:
--f(1)
--^
