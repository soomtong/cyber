use t 'test'

-- What the shared elements of slices still allow (N-61).
type H:
    n  int
    xs [][]str

-- A borrow of another field of the struct that holds the slice.
fn other_field() -> int:
    h := H{n=1, xs={{'a'.repeat(30), 'b'}, {'c'}}}
    n := &h.n
    w := h.xs
    w[0] = {'z'}
    return n.* + w[0].len()

-- Replacing the whole slice leaves the old elements to the range.
fn replace_whole() -> str:
    xs := [][]str{{'a'.repeat(30), 'b'}, {'c'}}
    v := xs[0..1]
    t := &v[0][0]
    xs = {{'q'}}
    return t.* + xs[0][0]

-- The borrow ends before the write.
fn borrow_ended() -> str:
    xs := [][]str{{'a', 'b'}, {'c'}}
    v := xs[0..1]
    t := &v[0][0]
    first := t.*
    xs[0] = {'z'}
    return first + v[0][0]

-- Elements that are not managed are written in place.
fn plain_elems() -> int:
    xs := []int{1, 2, 3}
    t := &xs[0]
    v := xs[0..2]
    v[0] = 9
    return t.*

-- Buffers swapped with `move` in a loop share nothing.
fn swap_moved() -> str:
    order := []str{'b', 'a'}
    other := []str{'', ''}
    for 0..3 |i|:
        other[0] = order[1]
        merged := move other
        other = move order
        order = move merged
    return order[0]

-- A slice declared in the loop ends with the iteration.
fn loop_local() -> int:
    var rest []str = {'a', 'b', 'c'}
    while rest.len() > 1:
        var others []str = {}
        for rest[1..] |p|:
            others += p
        rest = others
    return rest.len()

t.eq(other_field(), 2)
t.eq(replace_whole(), 'a'.repeat(30) + 'q')
t.eq(borrow_ended(), 'az')
t.eq(plain_elems(), 9)
t.eq(swap_moved(), 'a')
t.eq(loop_local(), 1)

--cytest: pass
