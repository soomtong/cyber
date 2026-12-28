-- A method replaces a field of its receiver. The caller lends an element of a copy of that field, so the field holds
-- its inner buffers alone, and a borrow into them comes through `self` (N-221).
type It:
    s str

fn mk(s str) -> It:
    return It{s: s.concat('!')}

type Db:
    items [][]It

fn (&Db) update(p &&[]It):
    t := &self.items[0][0].s
    p.* = {mk('z')}
    print(t.*)

db := Db{items: {{mk('a')}, {mk('b')}}}
items := db.items
db.update(&&items[0])

--cytest: panic
--panic: Cannot change `the elements of a list` while a local borrows `self.items[0][0].s`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():14:5 Db.update:
--    p.* = {mk('z')}
--    ^
--@MainPath():19:1 main:
--db.update(&&items[0])
--^
