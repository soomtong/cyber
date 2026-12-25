-- A function gets the list in a value, and changes the element that another argument borrows (N-218).
type It:
    s str

type Table:
    rows []It

fn (&&Table) put(src &It, i int):
    self.rows[i] = It{s: 'junk'.concat('!')}
    print(src.s)

t := Table{rows: {It{s: 'a'.concat('!')}, It{s: 'b'.concat('!')}}}
rows := t.rows
t.put(&rows[1], 0)
t.put(&rows[1], 1)

--cytest: panic
--panic: Cannot change `self.rows[i]` while a call or a loop up the stack borrows `rows[1]`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():9:5 Table.put:
--    self.rows[i] = It{s: 'junk'.concat('!')}
--    ^
--@MainPath():15:1 main:
--t.put(&rows[1], 1)
--^
