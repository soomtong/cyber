-- A function named like a builtin type, as `random.int` and `random.float`. A type position names the builtin
-- type, not the function.
use t 'test'

fn float() -> float:
    return 1.5

fn int(x float) -> int:
    return 2

fn pair() -> [2]int:
    return {int(0.0), 3}

fn maybe(ok bool) -> ?float:
    if ok:
        return float()
    return none

fn widths() -> []int:
    return {int(1.0)}

t.eq(1.5, float())
t.eq(2, int(1.0))
t.eq(3, pair()[1])
t.eq(1.5, maybe(true).?)
t.eq(true, maybe(false) == none)
t.eq(2, widths()[0])
t.eq(2, as[int] 2.0.abs() + 0)

--cytest: pass
