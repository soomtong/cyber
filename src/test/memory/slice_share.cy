use t 'test'

-- What copies of a slice that share its elements still allow (N-61).
type H:
    n  int
    xs [][]str

-- A borrow of another field of the struct that holds the slice.
fn other_field() -> int:
    h := H{n: 1, xs: {{'a'.repeat(30), 'b'}, {'c'}}}
    n := &h.n
    w := h.xs
    w[0] = {'z'}
    return n.* + w[0].len()

-- Replacing the whole slice leaves the old elements to the copy.
fn replace_whole() -> str:
    xs := [][]str{{'a'.repeat(30), 'b'}, {'c'}}
    v := xs[0..1]
    t := &v[0][0]
    xs = {{'q'}}
    xs[0] = {'r'}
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

-- Reordering the elements frees nothing.
fn reorder() -> str:
    xs := [][]str{{'a'.repeat(30)}, {'b'}, {'c'}}
    t := &xs[0][0]
    v := xs
    v.reverse()
    v.sort(|a, b| a[0] < b[0])
    return t.*

-- `for xs |&&x|` marks the elements once; a borrow after the loop is free again.
fn ex_loop() -> str:
    xs := [][]str{{'a'}, {'b'}}
    for xs |&&row|:
        row.* = {row.*[0] + 'x'}
    ys := xs
    t := &ys[0][0]
    return t.* + xs[1][0]

-- A capture borrowed from a slice declared in a loop ends with the iteration.
fn loop_local() -> int:
    var rest []str = {'a', 'b', 'c'}
    while rest.len() > 1:
        var others []str = {}
        for rest[1..] |p|:
            others += p
        rest = others
    return rest.len()


-- Leaving a loop with `break` or the function with `return` ends the marks.
fn left_loop(xs [][]str) -> str:
    for xs |&x|:
        if x.len() > 0:
            break
    ys := xs
    ys[0] = {'z'}
    return xs[0][0]

fn first_of(xs [][]str) -> str:
    t := &xs[0][0]
    return t.*

fn after_return() -> str:
    xs := [][]str{{'a'}, {'c'}}
    s := first_of(xs)
    ys := xs
    ys[0] = {'z'}
    return s + xs[0][0]

-- A loop over the elements of an inner slice, then another element of the outer one.
fn inner_loop() -> int:
    grid := [][]str{{'a', 'b'}, {'c'}}
    n := 0
    for grid[0] |&s|:
        n += s.len()
    grid[1] = {'z'}
    return n + grid[1].len()

t.eq(other_field(), 2)
t.eq(replace_whole(), 'a'.repeat(30) + 'r')
t.eq(borrow_ended(), 'az')
t.eq(plain_elems(), 9)
t.eq(reorder(), 'a'.repeat(30))
t.eq(ex_loop(), 'axbx')
t.eq(loop_local(), 1)
t.eq(left_loop({{'a'}, {'c'}}), 'z')
t.eq(after_return(), 'az')
t.eq(inner_loop(), 3)

--cytest: pass
