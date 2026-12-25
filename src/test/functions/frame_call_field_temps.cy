use t 'test'

-- The field of a large call result ends the result where it is read. Kept to the end of the statement, nine
-- results overflowed the frame: 'The function's locals and temporaries are too large.'
type Big:
    pad [8000]int
    x int

fn mk(x int) -> Big:
    return Big{pad: undef, x: x}

fn sum() -> int:
    return mk(0).x + mk(1).x + mk(2).x + mk(3).x + mk(4).x + mk(5).x + mk(6).x + mk(7).x + mk(8).x

fn list() -> []int:
    return {mk(0).x, mk(1).x, mk(2).x, mk(3).x, mk(4).x, mk(5).x, mk(6).x, mk(7).x, mk(8).x, mk(9).x}

t.eq(sum(), 36)
t.eq(list()[9], 9)

--cytest: pass
