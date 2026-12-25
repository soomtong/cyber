use test

-- An operator method that takes the right operand by borrow borrows it like the receiver, so that a type that
-- can not be copied has operators: `a < b` moves neither operand.

global deinits int = 0

type R struct:
    with NoCopy
    id int

fn (&R) @deinit():
    deinits += 1

fn (&R) `<`(o &R) -> bool:
    return self.id < o.id

fn (&R) `>`(o &R) -> bool:
    return self.id > o.id

fn (&R) `+`(o &R) -> int:
    return self.id + o.id

-- A copyable type takes its operands by value as before.
type P struct:
    n int

fn (P) `<`(o P) -> bool:
    return self.n < o.n

fn lt(x &R, y &R) -> bool:
    return x < y

fn run():
    a := R{id: 1}
    b := R{id: 2}
    test.eq(true, a < b)
    test.eq(false, b < a)
    test.eq(true, b > a)
    test.eq(3, a + b)

    -- Borrowed operands, on either side.
    test.eq(true, a < &b)
    test.eq(true, &a < b)
    test.eq(true, &a < &b)
    test.eq(3, &a + &b)
    test.eq(true, lt(&a, &b))

    -- A temporary operand.
    test.eq(true, R{id: 5} < R{id: 6})
    test.eq(2, deinits)

    -- The operands are still alive.
    test.eq(1, a.id)
    test.eq(2, b.id)

    -- `sort(less)` compares the borrowed elements, and `sort()` uses `<`.
    arr := Array[R]{R{id: 3}, R{id: 1}, R{id: 2}}
    arr.sort(|x, y| x > y)
    test.eq(3, arr[0].id)
    arr << R{id: 0}
    arr.sort()
    ids := []int{}
    for arr |&e|:
        ids += e.id
    test.eq_slice([]int{0, 1, 2, 3}, ids)
    test.eq(2, deinits)

    test.eq(true, P{n: 1} < P{n: 2})

    -- An operator method can be called by its backtick name.
    test.eq(true, a.`<`(&b))
    test.eq(3, a.`+`(&b))
    test.eq(false, P{n: 2}.`<`(P{n: 1}))

run()
test.eq(8, deinits)

--cytest: pass
