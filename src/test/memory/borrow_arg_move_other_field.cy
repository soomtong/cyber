use test

-- A call can move a field other than the one that it borrows.
type L:
    all Array[Array[int]]
    cur Array[int]
    pending []str
    items Map[str, []str]
l := L{all: Array[Array[int]]{}, cur: Array[int]{1}, pending: []str{'a'}, items: Map[str, []str]{}}
l.all.append(move l.cur)
l.cur = Array[int]{}
l.items.set('k', move l.pending)
test.eq(1, l.all.len())
test.eq(1, l.items['k'].len())

--cytest: pass
