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

fn deref(a ^float) -> float:
    return a.*

fn res() -> !float:
    return 4.5

fn res2() -> error!float:
    return 5.5

fn grouped(a (float), b ^(float)) -> (float):
    return a + b.*

t.eq(1.5, float())
t.eq(2, int(1.0))
t.eq(3, pair()[1])
t.eq(1.5, maybe(true).?)
t.eq(true, maybe(false) == none)
t.eq(2, widths()[0])
t.eq(2, as[int] 2.0.abs() + 0)
t.eq(2.5, deref(^2.5))
t.eq(4.5, res()!)
t.eq(5.5, res2()!)
t.eq(3.5, grouped(1.0, ^2.5))

--cytest: pass
