-- `reverse` moves the elements as bytes. An element with a `@copy` of the program is not copied and destructed, so a
-- borrow into it stays valid (N-228).
use test

type W:
    items []str

fn (&W) @copy() -> Self:
    return {items: self.items.clone()}

fn main():
    ws := []W{{items: {'a'.repeat(30)}}, {items: {'b'.repeat(30)}}, {items: {'c'.repeat(30)}}}
    t := &ws[0].items[0]
    ws.reverse()
    junk := []str{'z'.repeat(30)}
    test.eq(t.*, 'a'.repeat(30))
    test.eq(ws[2].items[0], 'a'.repeat(30))
    test.eq(ws[0].items[0], 'c'.repeat(30))
    test.eq(junk.len(), 1)
    print('ok')

--cytest: pass
