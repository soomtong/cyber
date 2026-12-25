use test

-- `sort(less)` and `reverse` move elements that can not be copied. `less` receives borrows.
-- See `docs/decisions/project_array_nocopy_elem.md`.

global deinits int = 0

type R struct:
    with NoCopy
    id  int
    tag int

fn (&R) @deinit():
    deinits += 1

fn by_tag_desc(a &R, b &R) -> bool:
    return a.tag > b.tag

-- A lambda. The sort is stable: equal ids keep their order.
if true:
    a := Array[R]{R{id: 2, tag: 0}, R{id: 1, tag: 1}, R{id: 3, tag: 2}, R{id: 1, tag: 3}, R{id: 2, tag: 4}}
    a.sort(|x, y| x.id < y.id)
    tags := []int{}
    for a |&e|:
        tags += e.tag
    test.eq_slice([]int{1, 3, 0, 4, 2}, tags)
    test.eq(0, deinits)

    -- A named function.
    a.sort(by_tag_desc)
    test.eq(4, a[0].tag)
    test.eq(0, a[4].tag)

    a.reverse()
    test.eq(0, a[0].tag)
    test.eq(2, a[2].tag)
    test.eq(4, a[4].tag)
    test.eq(0, deinits)
test.eq(5, deinits)

-- Empty and single element arrays.
deinits = 0
if true:
    e := Array[R]{}
    e.sort(|x, y| x.id < y.id)
    e.reverse()
    test.eq(0, e.len())
    one := Array[R]{R{id: 7, tag: 0}}
    one.sort(|x, y| x.id < y.id)
    one.reverse()
    test.eq(7, one[0].id)
test.eq(1, deinits)

-- Arrays of arrays.
if true:
    aa := Array[Array[int]]{}
    aa.append({1, 2, 3})
    aa.append({4})
    aa.append({5, 6})
    aa.sort(|x, y| x.len() < y.len())
    test.eq(4, aa[0][0])
    test.eq(5, aa[1][0])
    test.eq(1, aa[2][0])

-- Copyable elements still take values.
if true:
    b := Array[int]{3, 1, 2}
    b.sort(|x, y| x > y)
    test.eq(3, b[0])
    test.eq(1, b[2])

--cytest: pass
