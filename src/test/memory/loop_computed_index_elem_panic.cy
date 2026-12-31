-- A loop over a list at a computed index marks the buffer of that list too, so a borrow into an element that the
-- capture lends is checked against a write through a copy (N-324).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn main():
    rows := [][]It{{mk(1)}, {mk(50)}}
    k := 1
    for rows[k - 1] |&r|:
        v := &r.ns[0]
        print(v.*)
        w := rows[0]
        w[0] = mk(100)
        print(v.*)

--cytest: panic
--panic: Cannot change `w[0]` while a call or a loop up the stack borrows `rows[k - 1]`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():14:9 main:
--        w[0] = mk(100)
--        ^
--@MainPath(): main
