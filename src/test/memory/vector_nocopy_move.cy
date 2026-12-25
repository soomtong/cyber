use test

-- A vector of elements that can not be copied (`[2]R`) can not be copied either. It moves like its elements,
-- so that each element is deinitialized once.

global deinits int = 0

type R struct:
    with NoCopy
    id int

fn (&R) @deinit():
    deinits += 1

type Box struct:
    v [2]R

fn take(v [2]R) -> int:
    return v[0].id + v[1].id

fn make(a int) -> [2]R:
    return [2]R{R{id: a}, R{id: a + 1}}

fn moves():
    -- An initializer and an argument move the vector.
    v := [2]R{R{id: 1}, R{id: 2}}
    w := v
    test.eq(1, w[0].id)
    test.eq(3, take(w))
    test.eq(2, deinits)

    -- A field, and the struct that holds it.
    b := Box{v: make(3)}
    c := b
    test.eq(4, c.v[1].id)

    -- An option payload.
    o := ?[2]R(make(5))
    if o |x|:
        test.eq(5, x[0].id)
    test.eq(4, deinits)

    -- An `Array` element.
    arr := Array[[1]R]{}
    arr << [1]R{R{id: 7}}
    test.eq(7, arr[0][0].id)

    -- A vector of arrays.
    va := [2]Array[int]{Array[int]{1}, Array[int]{2, 3}}
    vb := va
    test.eq(2, vb[1].len())

moves()
test.eq(7, deinits)

--cytest: pass
